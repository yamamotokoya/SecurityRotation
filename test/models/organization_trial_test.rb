require "test_helper"

# 試用の日にち・アンケートでの延長・試用中の法人の機能と、試用のあとの開け閉め(Organization の先頭)
class OrganizationTrialTest < ActiveSupport::TestCase
  setup do
    @organization = organizations(:one)
  end

  # 今日が申し込みから day 日目になる個人プランの会社にする
  def start_personal(day:, trial_days: Organization::TRIAL_DAYS)
    signup_date = Date.current - (day - 1)
    @organization.update!(plan: "personal", trial_started_at: signup_date.in_time_zone + 10.hours,
                          trial_ends_at: Organization.trial_end_for(signup_date, trial_days), trial_extended_at: nil)
  end

  test "申し込むと、申し込んだ日時を残し、試用は14日目の 23:59:59(日本時間)まで" do
    now = Time.zone.local(2026, 11, 20, 22, 30)
    organization = Organization.start_personal_trial(name: "新しい会社", now:)
    assert_equal now, organization.trial_started_at
    assert_equal Time.zone.local(2026, 12, 3, 23, 59, 59), organization.trial_ends_at
    assert_equal Date.new(2026, 11, 20), organization.signup_date
    assert_equal Time.zone.local(2026, 12, 17, 23, 59, 59), organization.extended_trial_ends_at
    assert_equal "2週間", Organization.trial_label
    assert_equal "4週間", Organization.extended_total_label
  end

  test "申し込んだ日時の無い行は、試用の終わる日を14日目とみなして申し込んだ日を逆算する" do
    @organization.update!(plan: "personal", trial_started_at: nil, trial_ends_at: Time.zone.local(2026, 12, 1, 20, 0))
    assert_equal Date.new(2026, 11, 18), @organization.signup_date
    assert_equal 14, @organization.signup_day_number(Date.new(2026, 12, 1))
    assert_equal Time.zone.local(2026, 12, 1, 23, 59, 59), @organization.original_trial_ends_at
    # 新しい決まりで作った会社なら、逆算しても申し込んだ日に戻る
    started = Organization.start_personal_trial(name: "x", now: Time.zone.local(2026, 11, 20, 9, 0))
    started.trial_started_at = nil
    assert_equal Date.new(2026, 11, 20), started.signup_date
    @organization.update!(trial_ends_at: nil)
    assert_nil @organization.signup_date
    assert_nil @organization.signup_day_number
  end

  test "試用中に1回だけ延ばせる。延ばすと28日目の終わりまで" do
    start_personal(day: 10)
    assert @organization.trial_extendable?
    assert @organization.extend_trial!
    assert_equal Organization.trial_end_for(Date.current - 9, 28), @organization.reload.trial_ends_at
    assert @organization.trial_extended?
    assert_not @organization.trial_extendable?
    assert_not @organization.extend_trial!, "2回目は延ばさない"
    assert_equal Organization.trial_end_for(Date.current - 9, 28), @organization.reload.trial_ends_at
  end

  test "別々に読んだ同じ会社から同時に延ばしても、延びるのは1回(ロックしてから確かめる)" do
    start_personal(day: 10)
    first = Organization.find(@organization.id)
    second = Organization.find(@organization.id)
    assert first.extend_trial!
    assert_not second.extend_trial!
  end

  test "試用が終わった会社・前の決まり(30日)の会社・法人・見本は延ばさない" do
    start_personal(day: 15)
    assert_not @organization.trial_extendable?
    assert_not @organization.extend_trial!

    start_personal(day: 10, trial_days: 30)
    assert_not @organization.trial_extendable?, "延ばした先(28日目)が今の終わり(30日目)より早い"

    start_personal(day: 10)
    @organization.update!(plan: "corporate")
    assert_not @organization.trial_extendable?
    @organization.update!(plan: "personal", demo_expires_at: 1.hour.from_now)
    assert_not @organization.trial_extendable?
  end

  test "試用中は法人の機能を使える。試用のあと(無料・支払い中)は使えない" do
    start_personal(day: 3)
    assert @organization.corporate_features?
    assert @organization.csv_export?
    assert @organization.trouble_reports?
    assert_nil @organization.record_view_days
    assert_nil @organization.site_limit
    assert_nil @organization.user_limit
    assert_nil @organization.attendance_limit

    start_personal(day: 15)
    [ nil, "active" ].each do |status|
      @organization.update!(subscription_status: status)
      assert_not @organization.corporate_features?, status.inspect
      assert_not @organization.csv_export?
      assert_not @organization.trouble_reports?
      assert_equal Organization::PERSONAL_SITE_LIMIT, @organization.site_limit
      assert_equal Organization::PERSONAL_USER_LIMIT, @organization.user_limit
    end

    @organization.update!(trial_ends_at: 3.days.from_now, subscription_status: "trialing")
    assert @organization.corporate_features?, "試用中に支払いを登録していても、試用中は法人の機能を使える"
  end

  test "試用のあとは、いちばん先に作った現場と、いちばん先に登録した管理者だけ使える" do
    newer_admin = @organization.users.create!(email_address: "newer-admin@example.com", password: "password1", role: "admin")
    start_personal(day: 3)
    assert_equal @organization.sites.ids.sort, @organization.usable_sites.ids.sort
    assert @organization.user_usable?(users(:two))
    assert @organization.user_usable?(newer_admin)

    start_personal(day: 15)
    assert_equal [ sites(:one).id ], @organization.usable_sites.ids
    assert @organization.site_usable?(sites(:one))
    assert_not @organization.site_usable?(sites(:two))
    assert_not @organization.site_usable?(sites(:other)), "ほかの会社の現場"
    assert @organization.user_usable?(users(:one))
    assert_not @organization.user_usable?(users(:two)), "現場の責任者"
    assert_not @organization.user_usable?(newer_admin), "あとから足した管理者"
    assert_not @organization.user_usable?(User.new(organization: organizations(:other)))

    # いちばん先の現場を消すと、残りのうちいちばん先の現場が使える(使えるのは常に1つ)
    Current.set(site: nil) { sites(:one).destroy_with_data! }
    assert_equal [ sites(:two).id ], @organization.reload.usable_sites.ids

    @organization.update!(plan: "corporate")
    assert @organization.user_usable?(newer_admin)
    assert_equal [ sites(:two).id ], @organization.usable_sites.ids
  end

  test "試用中の1日・1現場の出勤の最大人数" do
    start_personal(day: 15)
    assert_equal 0, @organization.trial_max_attendance

    Current.set(site: sites(:one)) do
      12.times { |i| Staff.create!(name: "出勤#{i}", employee_number: "M#{i}").work_histories.create!(work_date: Date.current - 3) }
      Staff.create!(name: "試用の前", employee_number: "M-old").work_histories.create!(work_date: Date.current - 30)
    end
    Current.set(site: sites(:two)) do
      5.times { |i| Staff.create!(name: "別の現場#{i}", employee_number: "N#{i}").work_histories.create!(work_date: Date.current - 3) }
    end
    assert_equal 12, @organization.trial_max_attendance, "1つの現場・1日あたりで数える(現場を足さない)"

    # 勤務を分けた現場で、同じ人が早番と遅番の2つの勤務に入っても1人と数える(SiteShift の先頭)
    Current.set(site: sites(:one)) do
      Staff.where(employee_number: %w[M0 M1]).each do |staff|
        staff.work_histories.create!(work_date: Date.current - 3, site_shift: SiteShift.create!(start_time: "06:00", end_time: "14:00"))
      end
    end
    assert_equal 12, @organization.trial_max_attendance, "同じ人の同じ日の行がいくつあっても1人"
  end

  test "選ぶ画面: 試用が終わった、まだ選んでいない・支払いを登録していない個人プランに、1回だけ全面で出し、そのあと7日間は帯" do
    start_personal(day: 10)
    assert_not @organization.plan_choice_open?, "試用中"

    start_personal(day: 15)
    assert @organization.plan_choice_due?
    assert_not @organization.plan_choice_banner?
    @organization.update!(plan_choice_shown_at: Time.current)
    assert_not @organization.plan_choice_due?
    assert @organization.plan_choice_banner?
    travel 8.days do
      assert_not @organization.plan_choice_banner?
    end
    @organization.update!(plan_choice: "free", plan_chosen_at: Time.current)
    assert_not @organization.plan_choice_open?

    start_personal(day: 15)
    @organization.update!(plan_choice: nil, plan_chosen_at: nil, plan_choice_shown_at: nil, stripe_subscription_id: "sub_x", subscription_status: "active")
    assert_not @organization.plan_choice_open?, "支払いを登録した会社"

    @organization.update!(stripe_subscription_id: nil, subscription_status: nil, trial_started_at: nil)
    assert_not @organization.plan_choice_open?, "申し込んだ日時の無い行"

    start_personal(day: 15 + Organization::PLAN_CHOICE_DAYS)
    assert_not @organization.plan_choice_due?, "試用の終わりから日がたちすぎた会社には全面で出さない"
  end
end
