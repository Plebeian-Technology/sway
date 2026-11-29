# frozen_string_literal: true

require "rails_helper"
require "rake"

module DevApiKeySpecHelpers
  def capture_dev_api_key_output(rake_task)
    output = StringIO.new
    previous_stdout = $stdout
    begin
      $stdout = output
      rake_task.invoke
    ensure
      $stdout = previous_stdout
    end
    output.string
  end
end

RSpec.describe "sway:dev:api_key" do
  include DevApiKeySpecHelpers

  let(:task) { Rake::Task["sway:dev:api_key"] }

  before(:all) do
    Rails.application.load_tasks unless Rake::Task.task_defined?("sway:dev:api_key")
  end

  before { task.reenable }

  it "creates a developer key for an admin in development and prints only the two SWAY_API_ lines" do
    admin_user = create(:user, :sway_admin)
    expect(admin_user.is_sway_api_user?).to be(false)
    phone = admin_user.phone || raise("expected admin user phone")

    allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("development"))

    formatted_phone = "+1 (#{phone[0, 3]}) #{phone[3, 3]}-#{phone[6, 4]}"
    output = with_env("PHONE" => formatted_phone, "API_KEY_HMAC_SECRET_KEY" => "dev-hmac-secret") do
      capture_dev_api_key_output(task)
    end

    lines = output.lines(chomp: true)
    expect(lines.size).to eq(2)
    expect(lines[0]).to match(/\ASWAY_API_KEY=[a-f0-9]+\z/)
    expect(lines[1]).to eq("SWAY_API_BASE_URL=https://localhost:3333")

    token = lines[0].delete_prefix("SWAY_API_KEY=")
    expect(lines.drop(1).any? { |line| line.include?(token) }).to be(false)

    developer_keys = admin_user.api_keys.where(user_device_id: nil)
    expect(developer_keys.count).to eq(1)

    with_env("API_KEY_HMAC_SECRET_KEY" => "dev-hmac-secret") do
      authenticated = ApiKey.authenticate_by_token(token)
      expect(authenticated).to eq(developer_keys.first)
      expect(authenticated&.bearer).to eq(admin_user)
    end
  end

  it "replaces the existing developer key when run twice while preserving device keys" do
    admin_user = create(:user, :sway_admin)
    device = create(:user_device, user: admin_user)
    device_key = ApiKey.create!(name: "Mobile", token: SecureRandom.hex, bearer: admin_user, user_device: device)

    allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("development"))

    first_output = with_env("PHONE" => admin_user.phone, "API_KEY_HMAC_SECRET_KEY" => "dev-hmac-secret") do
      capture_dev_api_key_output(task)
    end
    first_token = first_output.lines(chomp: true).first.to_s.delete_prefix("SWAY_API_KEY=")

    task.reenable

    second_output = with_env("PHONE" => admin_user.phone, "API_KEY_HMAC_SECRET_KEY" => "dev-hmac-secret") do
      capture_dev_api_key_output(task)
    end
    second_token = second_output.lines(chomp: true).first.to_s.delete_prefix("SWAY_API_KEY=")

    expect(second_token).not_to eq(first_token)
    expect(admin_user.api_keys.where(user_device_id: nil).count).to eq(1)
    expect(ApiKey.exists?(device_key.id)).to be(true)

    with_env("API_KEY_HMAC_SECRET_KEY" => "dev-hmac-secret") do
      expect(ApiKey.authenticate_by_token(first_token)).to be_nil
      expect(ApiKey.authenticate_by_token(second_token)).to eq(admin_user.api_keys.find_by!(user_device_id: nil))
    end
  end

  it "aborts outside development" do
    admin_user = create(:user, :sway_admin)

    with_env("PHONE" => admin_user.phone) do
      expect { task.invoke }.to raise_error(SystemExit, /development/i)
    end

    expect(admin_user.api_keys.count).to eq(0)
  end

  it "aborts for a non-admin user" do
    non_admin = create(:user)
    allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("development"))

    with_env("PHONE" => non_admin.phone, "API_KEY_HMAC_SECRET_KEY" => "dev-hmac-secret") do
      expect { task.invoke }.to raise_error(SystemExit, /admin/i)
    end

    expect(non_admin.api_keys.count).to eq(0)
  end

  it "aborts for an unknown or missing phone" do
    allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("development"))

    with_env("PHONE" => "4105559999", "API_KEY_HMAC_SECRET_KEY" => "dev-hmac-secret") do
      expect { task.invoke }.to raise_error(SystemExit, /user|phone/i)
    end

    task.reenable

    with_env("PHONE" => nil, "API_KEY_HMAC_SECRET_KEY" => "dev-hmac-secret") do
      expect { task.invoke }.to raise_error(SystemExit, /phone/i)
    end
  end

  it "aborts with a clear message when API_KEY_HMAC_SECRET_KEY is missing in development" do
    admin_user = create(:user, :sway_admin)
    allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("development"))

    with_env("PHONE" => admin_user.phone, "API_KEY_HMAC_SECRET_KEY" => nil) do
      expect { task.invoke }.to raise_error(SystemExit, /API_KEY_HMAC_SECRET_KEY/)
    end

    expect(admin_user.api_keys.count).to eq(0)
  end
end
