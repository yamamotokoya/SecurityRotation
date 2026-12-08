require "test_helper"

# /numbers の「試用のアンケートと延長」「試用のあとに選ぶ画面」「答えの内訳」(数え方は Funnel の先頭)
class FunnelTrialSurveyTest < ActiveSupport::TestCase
  ANSWERS = { time_saved: "less", daily_headcount: "11_20", site_kind: "facility", next_plan: "corporate" }.freeze

  def company(name, day:, **attrs)
    signup_date = Date.current - (day - 1)
    Organization.create!(name:, plan: "personal", created_at: signup_date.in_time_zone + 10.hours,
                         trial_started_at: signup_date.in_time_zone + 10.hours,
                         trial_ends_at: Organization.trial_end_for(signup_date, Organization::TRIAL_DAYS), **attrs)
  end

  def answer(organization, **attrs)
    Feedback.unscoped.create!(organization:, email_address: "#{organization.id}@example.com", plan_status: "trial", **ANSWERS, **attrs)
  end

  test "10日目に届いた会社・答えた会社・延ばした会社と、答えた/答えなかった会社の支払い" do
    early = company("9日目", day: 9)
    answered = company("答えて延ばした", day: 12, stripe_subscription_id: "sub_a", subscription_status: "trialing")
    answer(answered)
    answered.update!(trial_extended_at: Time.current)
    silent = company("答えなかった", day: 20)
    silent_paid = company("答えずに支払った", day: 20, stripe_subscription_id: "sub_b", subscription_status: "active")
    company("期間の外", day: 60)

    survey = Funnel.new((Date.current - 29)..Date.current).trial_survey
    assert_equal 3, survey[:reached]
    assert_equal 1, survey[:answered]
    assert_equal 1, survey[:extended]
    assert_equal 1, survey[:answered_paid]
    assert_equal 2, survey[:not_answered]
    assert_equal 1, survey[:not_answered_paid]
    assert_equal 1, survey[:extended_paid]
    assert_equal 0, survey[:extended_corporate]
    assert early && silent && silent_paid
  end

  test "選ぶ画面を出した会社と、選んだプランの内訳(個人を選んで実際に支払った数も)" do
    company("出しただけ", day: 16, plan_choice_shown_at: 1.day.ago)
    company("法人", day: 16, plan_choice_shown_at: 1.day.ago, plan_choice: "corporate", plan_chosen_at: 1.day.ago)
    company("個人で支払った", day: 16, plan_choice_shown_at: 1.day.ago, plan_choice: "personal", plan_chosen_at: 1.day.ago,
                                  stripe_subscription_id: "sub_c", subscription_status: "active")
    company("個人で支払わない", day: 16, plan_choice_shown_at: 1.day.ago, plan_choice: "personal", plan_chosen_at: 1.day.ago)
    company("無料", day: 16, plan_choice_shown_at: 1.day.ago, plan_choice: "free", plan_chosen_at: 1.day.ago)
    company("出していない", day: 16)

    choice = Funnel.new((Date.current - 29)..Date.current).plan_choice
    assert_equal({ shown: 5, corporate: 1, personal: 2, personal_paid: 1, free: 1, not_chosen: 1 }, choice)
  end

  test "答えの内訳は期間に届いた分を数え、一言だけの前の行は入れない" do
    organization = company("内訳", day: 12)
    answer(organization)
    answer(company("内訳2", day: 12), time_saved: "much_less", site_kind: "other_shift")
    Feedback.unscoped.insert_all([ { organization_id: organization.id, email_address: "old@example.com", body: "前の一言",
                                     plan_status: "free", created_at: Time.current, updated_at: Time.current } ])
    counts = Funnel.new((Date.current - 6)..Date.current).answer_counts
    assert_equal({ "less" => 1, "much_less" => 1 }, counts[:time_saved])
    assert_equal({ "facility" => 1, "other_shift" => 1 }, counts[:site_kind])
    assert_equal({ "11_20" => 2 }, counts[:daily_headcount])
  end

  test "今のお試し中のうち、アンケートで延ばした会社" do
    before = Funnel.new((Date.current - 6)..Date.current).current_in_extended_trial
    company("延長中", day: 20, trial_ends_at: 5.days.from_now, trial_extended_at: 6.days.ago)
    assert_equal before + 1, Funnel.new((Date.current - 6)..Date.current).current_in_extended_trial
  end
end
