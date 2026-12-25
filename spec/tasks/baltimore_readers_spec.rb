# frozen_string_literal: true

require "rails_helper"
require "rake"

RSpec.describe "legislation:readers:fetch" do
  before(:all) do
    Rails.application.load_tasks unless Rake::Task.task_defined?("legislation:readers:fetch")
  end

  it "retries a receipt-matched partial PDF and protects a manual PDF" do
    Dir.mktmpdir do |root|
      directory = Pathname(root)
      allow(Rails.root).to receive(:join).and_call_original
      allow(Rails.root).to receive(:join).with("tmp", "baltimore-readers").and_return(directory)
      with_env("BALTIMORE_LEGISTAR_TOKEN" => nil) do
        with_app_config(:legislation, legislation_root: root, legistar_enabled: true) do
          locale = create(:sway_locale, :baltimore)
          {"26-0271" => 10742, "26-0272" => 10743}.each do |number, id|
            create(:bill, sway_locale: locale, external_id: number, extracted_text: nil)
            metadata = Legislation::Paths.bill_metadata_file(number, sway_locale: locale.name)
            metadata.dirname.mkpath
            metadata.write({external_id: number, matter_id: id}.to_json)
            directory.join("#{number}.pdf").write("%PDF-1.7")
          end
          digest = Digest::SHA256.hexdigest("%PDF-1.7")
          directory.join("26-0271.api.sha256").write(digest)
          attachment = stub_request(:get, "https://webapi.legistar.com/v1/baltimore/Matters/10742/Attachments")
            .to_return(body: "[]")
          task = Rake::Task["legislation:readers:fetch"]
          task.reenable

          expect { task.invoke }.to output(/0 API downloads, 1 browser lookups, 0 left for later/).to_stdout

          expect(attachment).to have_been_requested.once
          expect(JSON.parse(directory.join("browser.json").read)).to eq(
            "26-0271" => {"id" => 10742, "replace_sha256" => digest}
          )
          expect(directory.join("26-0272.pdf").binread).to eq("%PDF-1.7")
        end
      end
    end
  end
end
