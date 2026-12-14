# frozen_string_literal: true

class OrganizationsController < ApplicationController
  # @lat: [[organizations-controller#Editing a shared organization]]
  include BillCreatorTabRedirects

  before_action :verify_is_sway_admin, only: %i[create update]
  before_action :set_organization, only: %i[show update]
  before_action :set_bill, only: %i[create]

  def index
    render json:
             Organization.eligible_for_locale(current_sway_locale&.id)
               # @lat: [[public-organizations-endpoint#Why the list preloads icons and the detail does not]]
               .with_attached_icon
               .includes(organization_bill_positions: :bill)
               .map(&:to_sway_json),
      status: :ok
  end

  def show
    organization = @organization
    if organization
      render json: organization.to_sway_json, status: :ok
    else
      # @lat: [[organizations-controller#A missing organization returns a real 404]]
      render_error(code: "not_found", message: "Organization not found.", status: :not_found)
    end
  end

  def create
    errored = false
    seen_organizations = Set.new
    # @lat: [[organizations-controller#Create errors retain their row and field shape]]
    errors = {
      organizations:
        organizations_params[:organizations].map do |_|
          {label: nil, value: nil, summary: nil, support: nil, icon_url: nil}
        end
    }

    ActiveRecord::Base.transaction do
      organizations_params[:organizations].each_with_index do |param, index|
        row = errors[:organizations][index]
        organization = find_or_initialize_organization_from_param(param, row)
        unless organization
          errored = true
          next
        end

        identity = [organization.sway_locale_id, Organization.name_key_for(organization.name)]
        unless seen_organizations.add?(identity)
          row[:label] = "Choose a different organization. This one already appears in the list."
          errored = true
          next
        end

        unless assign_icon(organization, param, row)
          errored = true
          next
        end

        if organization.save
          position =
            OrganizationBillPosition.find_or_initialize_by(
              organization:,
              bill: @bill
            )
          position.support = OrganizationBillPosition.normalize_support(param[:support]) || param[:support]
          # @lat: [[organization-position-removal#A Neutral position carries no testimony]]
          position.summary =
            if OrganizationBillPosition.neutral_support?(position.support)
              OrganizationBillPosition::DEFAULT_SUMMARY
            else
              param[:summary]
            end
          # @lat: [[news-org-position-persistence#Position origin and affiliation#Values and write paths]]
          if position.new_record? || !position.active? || position.support_changed? || position.summary_changed?
            position.source_kind = OrganizationBillPosition::SourceKind::SWAY_ADMIN
            position.source_url = nil
          end
          # @lat: [[organization-position-removal#A saved position is a published one]]
          position.active = true

          unless position.save
            errored = true
            # @lat: [[organizations-controller#Create errors retain their row and field shape]]
            position.errors.objects.each do |error|
              next unless errors[:organizations][index].key?(error.attribute)
              errors[:organizations][index][error.attribute] =
                "#{error.attribute.to_s.capitalize} #{error.message}"
            end
          end
        else
          errored = true
          organization.errors.objects.each do |error|
            attribute_by_key = {name: :label, id: :value, icon_url: :icon_url}
            attr = attribute_by_key[error.attribute]
            next unless attr.present? && errors[:organizations][index].key?(attr)
            errors[:organizations][index][attr] = "#{attr} #{error.message.capitalize}"
          end
        end
      end

      # @lat: [[organizations-controller#A failed batch rolls back every row write]]
      raise ActiveRecord::Rollback if errored
    end

    if errored
      respond_after_write(
        bill_creator_tab_path(
          bill_creator_tab_param,
          bill_id: @bill.id,
          default: :positions_bill_creator_path,
          event_key: "organizations"
        ),
        alert: "Error Saving Supporting/Opposing Arguments",
        errors: errors
      )
    else
      respond_after_write(
        bill_creator_tab_path(
          bill_creator_tab_param,
          bill_id: @bill.id,
          default: :positions_bill_creator_path,
          saved: "Supporting/Opposing Arguments Saved",
          event_key: "organizations"
        ),
        notice: "Supporting/Opposing Arguments Saved"
      )
    end
  end

  # @lat: [[organizations-controller#Editing a shared organization]]
  def update
    back_path =
      if params[:bill_id].present?
        bill_creator_tab_path(
          bill_creator_tab_param,
          bill_id: params[:bill_id],
          default: :positions_bill_creator_path,
          event_key: "organizations"
        )
      else
        new_bill_creator_path(bill_creator_tab: "positions")
      end

    organization = @organization
    return respond_after_write(back_path, alert: "Organization not found.") if organization.nil?

    if (params.key?(:scope) || organization.sway_locale_id.nil?) && params[:confirm_shared_change].to_s != "true"
      return respond_after_write(back_path, alert: "Confirm the change for every use of this organization.")
    end

    attributes = params.permit(:name).to_h
    if params.key?(:scope)
      case params[:scope]
      when "global"
        attributes[:sway_locale_id] = nil
      when "local"
        locale_id = Bill.where(id: params[:bill_id]).pick(:sway_locale_id)
        return respond_after_write(back_path, alert: "Choose a bill with a valid locale.") unless locale_id

        attributes[:sway_locale_id] = locale_id
      else
        return respond_after_write(back_path, alert: "Choose Local or Global.")
      end
    end

    if organization.update(attributes)
      notice = params.key?(:scope) ? "Organization updated." : "Organization renamed to #{organization.name}."
      respond_after_write(back_path, notice:)
    else
      action = params.key?(:scope) ? "update" : "rename"
      respond_after_write(back_path, alert: "Could not #{action} organization: #{organization.errors.full_messages.join(", ")}")
    end
  end

  private

  def set_bill
    @bill =
      Bill.includes(:organization_bill_positions, :sway_locale).find(
        organizations_params[:bill_id]
      )
  end

  # @lat: [[organizations-controller#A missing organization returns a real 404]]
  def set_organization
    @organization =
      Organization.includes(organization_bill_positions: :bill).find_by(
        id: (action_name == "show") ? OrganizationMerge.resolve(params[:id]) : params[:id]
      )
  end

  def organizations_params
    params.permit(
      :bill_id,
      organizations: %i[label value summary support scope icon_url icon_signed_id remove_icon confirm_shared_change]
    )
  end

  def assign_icon(organization, param, row)
    if param[:icon_signed_id].present? || param[:remove_icon].to_s == "true"
      if organization.persisted? && organization.sway_locale_id.nil? && param[:confirm_shared_change].to_s != "true"
        row[:icon_url] = "Confirm this icon change in every locale."
        return false
      end

      organization.icon = param[:icon_signed_id].presence
      organization.icon_url = nil
    elsif organization.new_record? && !our_own_asset_url?(param[:icon_url])
      organization.icon_url = param[:icon_url]
    end
    true
  end

  # @lat: [[organizations-controller#Icon addresses keep their source meaning]]
  def our_own_asset_url?(url)
    return true if url.blank?

    URI.parse(url.to_s).path.to_s.start_with?("/rails/active_storage/")
  rescue URI::InvalidURIError
    false
  end

  # @lat: [[organizations-controller#Choosing an organization for a bill]]
  def find_or_initialize_organization_from_param(param, row)
    eligible = Organization.eligible_for_locale(@bill.sway_locale_id)
    if param[:value].present? && !param[:value].to_s.match?(/\A-\d+\z/)
      organization = eligible.find_by(id: param[:value])
      row[:label] = "Choose an organization eligible for this bill." unless organization
      return organization
    end

    unless [nil, "local", "global"].include?(param[:scope])
      row[:label] = "Choose Local or Global."
      return
    end

    matches = eligible.with_name(param[:label]).limit(2).to_a
    if matches.size > 1
      row[:label] = "Select the local or global organization by name."
      return
    end
    locale_id = (param[:scope] == "global") ? nil : @bill.sway_locale_id
    match = matches.first
    return match if match && (param[:scope].nil? || match.sway_locale_id == locale_id)

    Organization.new(name: param[:label], sway_locale_id: locale_id)
  end
end
