# frozen_string_literal: true

require "rails_helper"

RSpec.describe RepresentativeReassignmentObserver do
  include ActiveJob::TestHelper

  let(:user) { create(:user) }
  let(:sway_locale) { create(:sway_locale) }

  before do
    clear_enqueued_jobs
  end

  describe ".observe_diff!" do
    context "when a user moves to a new district (district_changed)" do
      it "creates a district_changed record and enqueues DeliverReassignmentNotificationJob" do
        old_dist = create(:district, sway_locale:)
        new_dist = create(:district, sway_locale:)
        old_leg = create(:legislator, district: old_dist)
        new_leg = create(:legislator, district: new_dist)
        old_ul = create(:user_legislator, user:, legislator: old_leg)
        old_ud = create(:user_district, user:, district: old_dist)

        expect {
          described_class.observe_diff!(
            user: user,
            stale_district_ids: [old_dist.id],
            new_district_ids: [new_dist.id],
            stale_legislator_ids: [old_leg.id],
            new_legislator_ids: [new_leg.id],
            stored_uls: [old_ul],
            resolved_legislators: [new_leg],
            stored_user_districts: [old_ud],
            resolved_districts: [new_dist]
          )
        }.to change(RepresentativeReassignment, :count).by(1)
          .and have_enqueued_job(DeliverReassignmentNotificationJob).with(user.id)

        reassignment = RepresentativeReassignment.last
        expect(reassignment.reassignment_type).to eq("district_changed")
        expect(reassignment.district).to eq(new_dist)
        expect(reassignment.previous_district).to eq(old_dist)
        expect(reassignment.legislator).to eq(new_leg)
        expect(reassignment.previous_legislator).to eq(old_leg)
      end
    end

    context "when a successor is seeded for the same seat (successor_seeded)" do
      it "creates a successor_seeded record" do
        district = create(:district, sway_locale:)
        old_leg = create(:legislator, district:)
        new_leg = create(:legislator, district:)
        old_ul = create(:user_legislator, user:, legislator: old_leg)
        old_ud = create(:user_district, user:, district:)

        expect {
          described_class.observe_diff!(
            user: user,
            stale_district_ids: [],
            new_district_ids: [],
            stale_legislator_ids: [old_leg.id],
            new_legislator_ids: [new_leg.id],
            stored_uls: [old_ul],
            resolved_legislators: [new_leg],
            stored_user_districts: [old_ud],
            resolved_districts: [district]
          )
        }.to change(RepresentativeReassignment, :count).by(1)

        reassignment = RepresentativeReassignment.last
        expect(reassignment.reassignment_type).to eq("successor_seeded")
        expect(reassignment.district).to eq(district)
        expect(reassignment.legislator).to eq(new_leg)
        expect(reassignment.previous_legislator).to eq(old_leg)
      end

      it "pairs stale and new legislators by matching district_id rather than positional order" do
        dist_a = create(:district, sway_locale:, name: "MD1")
        dist_b = create(:district, sway_locale:, name: "MD2")
        old_leg_a = create(:legislator, sway_locale:)
        create(:legislator_term, :prior_term, legislator: old_leg_a, district: dist_a)
        old_leg_b = create(:legislator, sway_locale:)
        create(:legislator_term, :prior_term, legislator: old_leg_b, district: dist_b)

        new_leg_b = create(:legislator, district: dist_b)
        create(:legislator_term, legislator: new_leg_b, district: dist_b)
        new_leg_a = create(:legislator, district: dist_a)
        create(:legislator_term, legislator: new_leg_a, district: dist_a)

        old_ul_a = create(:user_legislator, user:, legislator: old_leg_a)
        old_ul_b = create(:user_legislator, user:, legislator: old_leg_b)
        old_ud_a = create(:user_district, user:, district: dist_a)
        old_ud_b = create(:user_district, user:, district: dist_b)

        described_class.observe_diff!(
          user: user,
          stale_district_ids: [],
          new_district_ids: [],
          stale_legislator_ids: [old_leg_a.id, old_leg_b.id],
          new_legislator_ids: [new_leg_b.id, new_leg_a.id],
          stored_uls: [old_ul_a, old_ul_b],
          resolved_legislators: [new_leg_b, new_leg_a],
          stored_user_districts: [old_ud_a, old_ud_b],
          resolved_districts: [dist_a, dist_b]
        )

        reassignment_a = user.representative_reassignments.find_by!(previous_legislator: old_leg_a)
        reassignment_b = user.representative_reassignments.find_by!(previous_legislator: old_leg_b)
        expect(reassignment_a.legislator).to eq(new_leg_a)
        expect(reassignment_a.district).to eq(dist_a)
        expect(reassignment_b.legislator).to eq(new_leg_b)
        expect(reassignment_b.district).to eq(dist_b)
      end
    end

    context "when the President's district arrives in the same diff as a successor" do
      it "still records successor_seeded for the replaced senator and nothing for the President" do
        maryland = create(:district, sway_locale:, name: "MD0")
        us0 = create(:district, sway_locale:, name: "US0")
        president_seat = Seat.create!(district: us0, seat_identifier: described_class::PRESIDENT_SEAT_IDENTIFIER, title: "President", chamber: "White House")
        president = create(:legislator, sway_locale:)
        create(:legislator_term, legislator: president, district: us0, seat: president_seat, title: "Pres.")
        old_senator = create(:legislator, district: maryland)
        new_senator = create(:legislator, district: maryland)
        old_ul = create(:user_legislator, user:, legislator: old_senator)
        old_ud = create(:user_district, user:, district: maryland)

        described_class.observe_diff!(
          user: user,
          stale_district_ids: [],
          new_district_ids: [us0.id],
          stale_legislator_ids: [old_senator.id],
          new_legislator_ids: [new_senator.id, president.id],
          stored_uls: [old_ul],
          resolved_legislators: [new_senator, president],
          stored_user_districts: [old_ud],
          resolved_districts: [maryland, us0]
        )

        expect(user.representative_reassignments.pluck(:reassignment_type)).to eq(["successor_seeded"])
        expect(user.representative_reassignments.first).to have_attributes(legislator: new_senator, previous_legislator: old_senator)
      end
    end

    context "when a seat becomes vacant (vacant_seat)" do
      it "creates a vacant_seat record with nil legislator" do
        district = create(:district, sway_locale:)
        old_leg = create(:legislator, district:)
        old_ul = create(:user_legislator, user:, legislator: old_leg)
        old_ud = create(:user_district, user:, district:)

        expect {
          described_class.observe_diff!(
            user: user,
            stale_district_ids: [district.id],
            new_district_ids: [],
            stale_legislator_ids: [old_leg.id],
            new_legislator_ids: [],
            stored_uls: [old_ul],
            resolved_legislators: [],
            stored_user_districts: [old_ud],
            resolved_districts: []
          )
        }.to change(RepresentativeReassignment, :count).by(1)

        reassignment = RepresentativeReassignment.last
        expect(reassignment.reassignment_type).to eq("vacant_seat")
        expect(reassignment.district).to eq(district)
        expect(reassignment.legislator).to be_nil
        expect(reassignment.previous_legislator).to eq(old_leg)
      end
    end

    context "when a seat is filled from vacancy (vacancy_filled)" do
      it "creates a vacancy_filled record with nil previous_legislator" do
        district = create(:district, sway_locale:)
        new_leg = create(:legislator, district:)

        expect {
          described_class.observe_diff!(
            user: user,
            stale_district_ids: [],
            new_district_ids: [],
            stale_legislator_ids: [],
            new_legislator_ids: [new_leg.id],
            stored_uls: [],
            resolved_legislators: [new_leg],
            stored_user_districts: [],
            resolved_districts: [district]
          )
        }.to change(RepresentativeReassignment, :count).by(1)

        reassignment = RepresentativeReassignment.last
        expect(reassignment.reassignment_type).to eq("vacancy_filled")
        expect(reassignment.district).to eq(district)
        expect(reassignment.legislator).to eq(new_leg)
        expect(reassignment.previous_legislator).to be_nil
      end
    end

    context "when reconciling an initial assignment" do
      it "creates zero records and does not enqueue delivery when initial_assignment is true" do
        district = create(:district, sway_locale:)
        new_leg = create(:legislator, district:)

        expect {
          described_class.observe_diff!(
            user: user,
            stale_district_ids: [],
            new_district_ids: [district.id],
            stale_legislator_ids: [],
            new_legislator_ids: [new_leg.id],
            stored_uls: [],
            resolved_legislators: [new_leg],
            stored_user_districts: [],
            resolved_districts: [district],
            initial_assignment: true
          )
        }.not_to change(RepresentativeReassignment, :count)

        expect(enqueued_jobs).to be_empty
      end

      it "suppresses legislators in suppressed_new_district_ids while notifying for other districts" do
        pending_district = create(:district, sway_locale:, name: "MD7")
        vacant_district = create(:district, sway_locale:, name: "MD0")
        pending_rep = create(:legislator, district: pending_district)
        create(:legislator_term, legislator: pending_rep, district: pending_district)
        filled_senator = create(:legislator, district: vacant_district)
        create(:legislator_term, legislator: filled_senator, district: vacant_district)

        expect {
          described_class.observe_diff!(
            user: user,
            stale_district_ids: [],
            new_district_ids: [pending_district.id, vacant_district.id],
            stale_legislator_ids: [],
            new_legislator_ids: [pending_rep.id, filled_senator.id],
            stored_uls: [],
            resolved_legislators: [pending_rep, filled_senator],
            stored_user_districts: [],
            resolved_districts: [pending_district, vacant_district],
            suppressed_new_district_ids: [pending_district.id]
          )
        }.to change(RepresentativeReassignment, :count).by(1)

        expect(RepresentativeReassignment.last).to have_attributes(
          reassignment_type: "vacancy_filled",
          legislator: filled_senator,
          district: vacant_district
        )
      end

      it "suppresses standalone vacancy_filled notices without enqueuing delivery when suppress_vacancy_filled is true" do
        shared_district = create(:district, sway_locale:, name: "MD0")
        co_serving_senator = create(:legislator, district: shared_district)
        create(:legislator_term, legislator: co_serving_senator, district: shared_district)

        expect {
          described_class.observe_diff!(
            user: user,
            stale_district_ids: [],
            new_district_ids: [],
            stale_legislator_ids: [],
            new_legislator_ids: [co_serving_senator.id],
            stored_uls: [],
            resolved_legislators: [co_serving_senator],
            stored_user_districts: [],
            resolved_districts: [shared_district],
            suppress_vacancy_filled: true
          )
        }.not_to change(RepresentativeReassignment, :count)

        expect(enqueued_jobs).to be_empty
      end

      it "still records successor_seeded, district_changed, and vacant_seat while suppressing vacancy_filled" do
        shared_district = create(:district, sway_locale:, name: "MD0")
        seat_1 = Seat.create!(district: shared_district, seat_identifier: "md-senate-1", title: "Sen.", chamber: "Senate")
        seat_2 = Seat.create!(district: shared_district, seat_identifier: "md-senate-2", title: "Sen.", chamber: "Senate")
        old_senator = create(:legislator, district: shared_district)
        create(:legislator_term, :prior_term, legislator: old_senator, district: shared_district, seat: seat_1)
        new_senator = create(:legislator, district: shared_district)
        create(:legislator_term, legislator: new_senator, district: shared_district, seat: seat_1)
        co_serving_senator = create(:legislator, district: shared_district)
        create(:legislator_term, legislator: co_serving_senator, district: shared_district, seat: seat_2)

        old_ul = create(:user_legislator, user:, legislator: old_senator)
        old_ud = create(:user_district, user:, district: shared_district)

        expect {
          described_class.observe_diff!(
            user: user,
            stale_district_ids: [],
            new_district_ids: [],
            stale_legislator_ids: [old_senator.id],
            new_legislator_ids: [co_serving_senator.id, new_senator.id],
            stored_uls: [old_ul],
            resolved_legislators: [co_serving_senator, new_senator],
            stored_user_districts: [old_ud],
            resolved_districts: [shared_district],
            suppress_vacancy_filled: true
          )
        }.to change(RepresentativeReassignment, :count).by(1)

        expect(user.representative_reassignments.pluck(:reassignment_type)).to eq(["successor_seeded"])
        expect(user.representative_reassignments.last).to have_attributes(
          legislator: new_senator,
          previous_legislator: old_senator,
          district: shared_district
        )

        old_dist = create(:district, sway_locale:, name: "MD1")
        new_dist = create(:district, sway_locale:, name: "MD2")
        moved_from = create(:legislator, district: old_dist)
        moved_to = create(:legislator, district: new_dist)
        moved_ul = create(:user_legislator, user:, legislator: moved_from)
        moved_ud = create(:user_district, user:, district: old_dist)

        expect {
          described_class.observe_diff!(
            user: user,
            stale_district_ids: [old_dist.id],
            new_district_ids: [new_dist.id],
            stale_legislator_ids: [moved_from.id],
            new_legislator_ids: [moved_to.id],
            stored_uls: [moved_ul],
            resolved_legislators: [moved_to],
            stored_user_districts: [moved_ud],
            resolved_districts: [new_dist],
            suppress_vacancy_filled: true
          )
        }.to change { user.representative_reassignments.district_changed.count }.by(1)

        vacant_dist = create(:district, sway_locale:, name: "MD3")
        departed = create(:legislator, district: vacant_dist)
        vacant_ul = create(:user_legislator, user:, legislator: departed)
        vacant_ud = create(:user_district, user:, district: vacant_dist)

        expect {
          described_class.observe_diff!(
            user: user,
            stale_district_ids: [vacant_dist.id],
            new_district_ids: [],
            stale_legislator_ids: [departed.id],
            new_legislator_ids: [],
            stored_uls: [vacant_ul],
            resolved_legislators: [],
            stored_user_districts: [vacant_ud],
            resolved_districts: [],
            suppress_vacancy_filled: true
          )
        }.to change { user.representative_reassignments.vacant_seat.count }.by(1)
      end
    end

    context "when diff is empty or already recorded (idempotency)" do
      it "creates zero records and does not enqueue delivery" do
        expect {
          described_class.observe_diff!(
            user: user,
            stale_district_ids: [],
            new_district_ids: [],
            stale_legislator_ids: [],
            new_legislator_ids: [],
            stored_uls: [],
            resolved_legislators: [],
            stored_user_districts: [],
            resolved_districts: []
          )
        }.not_to change(RepresentativeReassignment, :count)

        expect(enqueued_jobs).to be_empty
      end

      it "deduplicates repeated sweeps and rescues RecordNotUnique collisions without re-enqueuing notifications" do
        district = create(:district, sway_locale:)
        old_leg = create(:legislator, district:)
        new_leg = create(:legislator, district:)
        old_ul = create(:user_legislator, user:, legislator: old_leg)
        old_ud = create(:user_district, user:, district:)

        args = {
          user: user,
          stale_district_ids: [],
          new_district_ids: [],
          stale_legislator_ids: [old_leg.id],
          new_legislator_ids: [new_leg.id],
          stored_uls: [old_ul],
          resolved_legislators: [new_leg],
          stored_user_districts: [old_ud],
          resolved_districts: [district]
        }

        expect {
          described_class.observe_diff!(**args)
        }.to change(RepresentativeReassignment, :count).by(1)
          .and have_enqueued_job(DeliverReassignmentNotificationJob).with(user.id)

        clear_enqueued_jobs
        expect {
          described_class.observe_diff!(**args)
        }.not_to change(RepresentativeReassignment, :count)
        expect(enqueued_jobs).to be_empty
      end
    end
  end
end
