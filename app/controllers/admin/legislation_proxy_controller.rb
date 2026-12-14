# frozen_string_literal: true

module Admin
  class LegislationProxyController < ApplicationController
    before_action :verify_is_sway_admin

    def index
      response.headers["Cache-Control"] = "private, no-store"
      render_inertia_or_json(
        page: Pages::ADMIN_LEGISLATION_PROXY,
        props: {proxy: LegislationProxyStatusResource.new(LegislationProxyStatus.call).serializable_hash}
      )
    end
  end
end
