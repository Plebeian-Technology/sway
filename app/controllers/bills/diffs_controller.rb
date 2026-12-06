# frozen_string_literal: true

module Bills
  class DiffsController < ApplicationController
    skip_before_action :authenticate_sway_user!, only: %i[show]

    def show
      bill = Bill.unscope(where: :archived_at).find(params[:bill_id])

      respond_to do |format|
        format.json do
          report = BillDiffReport.call(bill)
          render json: report ? BillDiffResource.new(report).serializable_hash : nil
        end
      end
    end
  end
end
