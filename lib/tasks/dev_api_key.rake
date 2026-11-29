# frozen_string_literal: true

namespace :sway do
  namespace :dev do
    # @lat: [[identity-and-access#The phone number is the account#Admin and API phone lists represent separate privileges]]
    desc "Create or replace a development API key for an admin user (PHONE=...)"
    task api_key: :environment do
      unless Rails.env.development?
        abort("sway:dev:api_key can only run in development (current environment: #{Rails.env})")
      end

      phone = ENV["PHONE"].to_s.normalize_phone
      abort("PHONE is required (e.g. PHONE=5551234567)") if phone.blank?

      user = User.find_by(phone: phone)
      abort("No user found for that phone number") unless user
      abort("User is not a Sway admin (ADMIN_PHONES)") unless user.is_sway_admin?

      api_key = begin
        user.with_lock do
          user.api_keys.where(user_device_id: nil).destroy_all
          user.api_keys.create!(token: SecureRandom.hex)
        end
      rescue ApiKey::MissingHmacSecretError => e
        abort("Cannot create API key: #{e.message}. Set API_KEY_HMAC_SECRET_KEY in development.")
      end

      puts "SWAY_API_KEY=#{api_key.token}"
      puts "SWAY_API_BASE_URL=https://localhost:3333"
    end
  end
end
