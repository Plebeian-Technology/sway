# frozen_string_literal: true

class LegislationProxyStatusResource < ApplicationResource
  attributes :state, :exit_id, :ipv4, :ipv6, :verified_at_4, :verified_at_6,
    :established, :rejected, :started_at, :last_established_at, :last_rejected_at
end
