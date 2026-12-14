# frozen_string_literal: true

# == Schema Information
#
# Table name: organizations
# Database name: primary
#
#  id             :integer          not null, primary key
#  house          :boolean          default(FALSE), not null
#  icon_url       :string
#  name           :string           not null
#  name_key       :string           not null
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  sway_locale_id :integer
#
# Indexes
#
#  index_organizations_on_house                   (house) UNIQUE WHERE house = 1
#  index_organizations_on_normalized_global_name  (name_key) UNIQUE WHERE sway_locale_id IS NULL
#  index_organizations_on_normalized_local_name   (name_key,sway_locale_id) UNIQUE WHERE sway_locale_id IS NOT NULL
#  index_organizations_on_sway_locale_id          (sway_locale_id)
#
# Foreign Keys
#
#  sway_locale_id  (sway_locale_id => sway_locales.id)
#
class Organization < ApplicationRecord
  HOUSE_NAME = "Sway"

  belongs_to :sway_locale, optional: true
  has_one_attached :icon

  include MirrorsExternalAsset

  mirrors_external_asset(attachment_name: "icon", url_column: "icon_url")

  has_many :user_organization_memberships,
    inverse_of: :organization,
    dependent: :destroy
  has_many :organization_bill_positions,
    inverse_of: :organization,
    dependent: :destroy
  has_many :bills, through: :organization_bill_positions
  has_many :organization_follows, dependent: :destroy
  has_many :followers, through: :organization_follows, source: :user
  has_many :article_bills, dependent: :destroy

  normalizes :name, with: ->(name) { Organization.normalize_name(name) }
  before_validation :set_name_key
  validates :name, presence: true
  validate :unique_name_in_scope
  validates :sway_locale, presence: true, if: :sway_locale_id?
  validates :sway_locale, absence: {message: "must be blank for the house organization"}, if: :house?
  validate :linked_bills_match_locale, on: :update, if: -> { sway_locale_id? && will_save_change_to_sway_locale_id? }

  # @lat: [[domain-entities#Organizations and campaigns]]
  scope :eligible_for_locale, ->(locale_id) { where(sway_locale_id: [nil, locale_id].uniq) }
  scope :with_name, ->(name) { where(name_key: Organization.name_key_for(name)) }

  def self.normalize_name(name)
    name.to_s.squish
  end

  # @lat: [[domain-entities#Organizations and campaigns]]
  def self.name_key_for(name)
    normalize_name(name).downcase
  end

  def eligible_for_locale?(locale_id)
    sway_locale_id.nil? || sway_locale_id == locale_id
  end

  # @lat: [[organizations-memberships-controller-notes#The membership detail page]]
  def house_organization?
    return true if house?
    return false unless name.casecmp?(HOUSE_NAME)
    return false if Organization.exists?(house: true)

    sway_locale_id.nil? || !Organization.with_name(HOUSE_NAME).exists?(sway_locale_id: nil)
  end

  # @lat: [[organizations-controller-notes#What PUBLIC_FIELDS is, and the rule around it]]
  PUBLIC_FIELDS = %i[id name icon_url sway_locale_id created_at].freeze

  # @lat: [[organizations-controller-notes#managed_on_sway: an active member, batched across a list]]
  def self.managed_on_sway_ids(org_ids)
    UserOrganizationMembership
      .where(organization_id: org_ids, status: "active")
      .distinct
      .pluck(:organization_id)
  end

  # managed_on_sway: nil reads it from the database.
  def to_public_json(managed_on_sway: nil)
    initial = {} #: Hash[Symbol, untyped]
    payload = PUBLIC_FIELDS.each_with_object(initial) do |field, hash|
      case field
      when :icon_url
        # @lat: [[organizations-controller-notes#Why icon URL provenance rules exist]]
        hash[:icon_url] = mirrored_icon_url
      else
        hash[field] = public_send(field) if respond_to?(field)
      end
    end
    payload[:sway_locale_slug] = sway_locale&.city if respond_to?(:sway_locale)
    payload[:managed_on_sway] =
      managed_on_sway.nil? ? user_organization_memberships.where(status: "active").exists? : managed_on_sway
    payload
  end

  # @lat: [[bill-session-archiving#Bill session archiving#Active views]]
  def positions
    organization_bill_positions.joins(:bill)
  end

  # @lat: [[organizations-controller-notes#Why icon URL provenance rules exist]]
  def to_simple_builder
    Jbuilder.new do |o|
      o.id id
      o.sway_locale_id sway_locale_id
      o.name name
      o.icon_url mirrored_icon_url
    end
  end

  def to_builder
    Jbuilder.new do |o|
      o.id id
      o.sway_locale_id sway_locale_id
      o.name name
      o.icon_url mirrored_icon_url

      loaded_positions =
        if organization_bill_positions.loaded? && organization_bill_positions.all? { |p| p.association(:bill).loaded? }
          organization_bill_positions.select { |p| p.persisted? && p.active? && p.bill.present? && p.bill.archived_at.nil? }
        else
          positions.where(active: true)
        end
      o.positions loaded_positions.map(&:to_sway_json)
    end
  end

  def mirrored_icon_url
    MirroredAssetUrl.for(icon, fallback: icon_url)
  end

  # @lat: [[organization-follower-set-queries#notifiable_follower_set_for: the notify set across two sub-populations]]
  def notifiable_follower_set_for(change_types)
    follow_rows = organization_follows.select(
      :user_id, :notification_cadence,
      :notify_on_new_position, :notify_on_support_change, :notify_on_summary_change
    )

    follow_tuples = [] #: Array[[Integer, String]]
    follow_user_ids = [] #: Array[Integer]

    follow_rows.each do |follow|
      follow_user_ids << follow.user_id
      next if change_types.all? { |ct| follow.muted_for?(ct) }

      follow_tuples << [follow.user_id, follow.notification_cadence]
    end

    member_user_ids = user_organization_memberships
      .where(status: :active)
      .where.not(user_id: follow_user_ids)
      .pluck(:user_id)

    member_tuples = [] #: Array[[Integer, String]]

    unless member_user_ids.empty?
      User.where(id: member_user_ids).pluck(
        :id,
        :org_position_cadence_default,
        :notify_on_new_position_default,
        :notify_on_support_change_default,
        :notify_on_summary_change_default
      ).each do |uid, cadence, on_new, on_support, on_summary|
        enabled = change_types.any? do |ct|
          case ct
          when :new_position then on_new
          when :support_change then on_support
          when :summary_change then on_summary
          else false
          end
        end
        next unless enabled

        member_tuples << [uid, cadence]
      end
    end

    follow_tuples + member_tuples
  end

  private

  def set_name_key
    self.name_key = Organization.name_key_for(name)
  end

  def unique_name_in_scope
    return if name.blank?

    duplicates = Organization.where(name_key:, sway_locale_id:).where.not(id:)
    errors.add(:name, :taken, value: name) if duplicates.exists?
  end

  def linked_bills_match_locale
    foreign_bills = Bill.unscope(where: :archived_at).where.not(sway_locale_id: sway_locale_id)
    linked_positions = organization_bill_positions.where(bill: foreign_bills)
    linked_campaigns = Campaign.where(organization: self, bill: foreign_bills)
    linked_articles = article_bills.where(bill: foreign_bills)
    if linked_positions.exists? || linked_campaigns.exists? || linked_articles.exists?
      errors.add(:sway_locale, "must include the locale of every linked bill")
    end
  end
end
