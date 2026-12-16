# frozen_string_literal: true

require "open3"

module AscCredentials
  def self.load_from_bitwarden!
    abort "Set BW_SESSION to an unlocked Bitwarden session." if ENV["BW_SESSION"].to_s.empty?

    credentials = %w[APP_STORE_CONNECT_API_KEY_ID APP_STORE_CONNECT_ISSUER_ID].to_h do |name|
      item = "SWAY_#{name}"
      output, _stderr, status = Open3.capture3("bw", "get", "password", item)
      value = output.strip
      abort "Unable to read #{item} from Bitwarden." unless status.success? && !value.empty?

      [name, value]
    end
    ENV.update(credentials)
  rescue Errno::ENOENT
    abort "The Bitwarden CLI (bw) is required."
  end
end
