# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Public pages on older browsers", type: :system, js: true do
  # @lat: [[application-entrypoint-bootstrap-notes#Why both entrypoints provide Object.hasOwn]]
  it "stores the privacy page in history when native cloning and own-property checks are unavailable" do
    browser = page.driver.browser
    result = browser.execute_cdp(
      "Page.addScriptToEvaluateOnNewDocument",
      source: "delete window.structuredClone; delete Object.hasOwn;"
    )
    script_id = result.fetch("identifier")

    visit "/privacy"

    expect(page).to have_css("h1", text: "Privacy Policy")
    wait_until { page.evaluate_script("Boolean(window.history.state?.page)") }
  ensure
    if script_id
      browser.execute_cdp("Page.removeScriptToEvaluateOnNewDocument", identifier: script_id)
    end
  end
end
