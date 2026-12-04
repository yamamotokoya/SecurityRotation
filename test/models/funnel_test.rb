require "test_helper"

# 入口から支払いまでの数(Funnel の先頭)
class FunnelTest < ActiveSupport::TestCase
  def signup!(name, created_at:)
    travel_to(created_at) do
      org = Organization.start_personal_trial(name:)
      org.save!
      org.sites.create!(name:)
      org
    end
  end

  setup do
    @range = (Date.current - 29)..Date.current
    DailyPageVisit.create!(date: Date.current - 1, page: "landing", visitors: 100, views: 120)
    DailyPageVisit.create!(date: Date.current - 40, page: "landing", visitors: 999, views: 999) # 期間の外
    DailyPageVisit.create!(date: Date.current - 1, page: "signup", source: "internal", visitors: 12, views: 14)
    DailyPageVisit.create!(date: Date.current - 1, page: "apply", source: "internal", visitors: 4, views: 4)

    @started = signup!("時間割を作った", created_at: 10.days.ago)
    @paid = signup!("支払った", created_at: 5.days.ago)
    @idle = signup!("何もしていない", created_at: 3.days.ago)
    @late = signup!("試用のあとで作った", created_at: 20.days.ago)
    @old = signup!("期間の前", created_at: 60.days.ago)
    # 申し込んだが、現場の登録で止まった会社(現場が無い)
    travel_to(2.days.ago) { Organization.start_personal_trial(name: Organization::UNNAMED).save! }

    ScheduleChangeLog.create!(site: @started.sites.first, work_date: Date.current, summary: "時間割の一括作成", created_at: 9.days.ago)
    ScheduleChangeLog.create!(site: @idle.sites.first, work_date: Date.current, summary: "名札の入れ替え")
    @late.update!(trial_ends_at: 2.days.ago)
    ScheduleChangeLog.create!(site: @late.sites.first, work_date: Date.current, summary: "班「A」の時間割の作成", created_at: 1.day.ago)
    # コマが残っている会社(変更の記録が無くても数える)
    group = RotationGroup.unscoped.create!(site: @paid.sites.first, name: "A班")
    ScheduleSlot.unscoped.create!(rotation_group: group, staff: staffs(:one), work_date: Date.current, start_time: "08:00", end_time: "08:30")
    @paid.update!(stripe_subscription_id: "sub_test_1", subscription_status: "canceled")
    @idle.update!(stripe_subscription_id: "sub_test_2", subscription_status: "incomplete")
    # 状態がまだ写っていない(NULL)会社も、支払いの登録として数える
    @late.update!(stripe_subscription_id: "sub_test_3", subscription_status: nil)

    CorporateApplication.create!(company_name: "A警備", office_name: "本社", contact_name: "佐藤", email_address: "a@example.com",
                                 billing_cycle: "monthly", payment_method: "invoice")
  end

  test "個人の流れ: LP → 申し込みの画面 → 申し込み → 現場を登録した → 使い始めた → 支払い" do
    steps = Funnel.new(@range).personal_steps
    assert_equal [ 100, 12, 5, 4, 2, 2 ], steps.map(&:count)
    assert_equal [ nil, 12, 42, 80, 50, 100 ], steps.map(&:rate)
  end

  test "法人の流れ: LP → 法人の申し込みの画面 → 法人の申し込み" do
    steps = Funnel.new(@range).corporate_steps
    assert_equal [ 100, 4, 1 ], steps.map(&:count)
  end

  test "日ごとの人数は0の日も入れて期間の日数ぶん" do
    daily = Funnel.new(@range).daily_landing
    assert_equal 30, daily.size
    assert_equal 100, daily.to_h[Date.current - 1]
    assert_equal 0, daily.to_h[Date.current]
  end

  test "LP の人数・回数・日ごと・来た元から、サイト内から開いた分を外す(前の数え方で人数に入った分も)" do
    DailyPageVisit.create!(date: Date.current - 1, page: "landing", source: "internal", visitors: 58, views: 62)
    funnel = Funnel.new(@range)
    assert_equal 100, funnel.landing_visitors
    assert_equal 120, funnel.landing_views
    assert_equal 62, funnel.landing_internal_views
    assert_equal 100, funnel.daily_landing.to_h[Date.current - 1]
    assert_equal 100, funnel.personal_steps.first.count
    refute_includes funnel.top_sources.map(&:first), "internal"
  end

  test "公式アカウント(X・Threads・Instagram)から来た人を、紹介ページと現場の手引きで分けて数える" do
    day = Date.current - 1
    DailyPageVisit.create!(date: day, page: "landing", source: "t.co", utm_source: "x", visitors: 7, views: 9)
    DailyPageVisit.create!(date: day, page: "landing", source: "internal", utm_source: "x", visitors: 50, views: 50) # サイト内は入れない
    DailyPageVisit.create!(date: day, page: "landing", source: "threads", utm_source: "threads", visitors: 3, views: 3)
    DailyPageVisit.create!(date: day, page: "guide/break-rotation", source: "instagram.com", utm_source: "instagram", visitors: 2, views: 2)
    DailyPageVisit.create!(date: day, page: "guide", source: "direct", utm_source: "x", visitors: 1, views: 1)

    rows = Funnel.new(@range).sns_rows
    assert_equal [ [ "X", 7, 1 ], [ "Threads", 3, 0 ], [ "Instagram", 0, 2 ], [ "YouTube", 0, 0 ], [ "TikTok", 0, 0 ] ], rows.map { |row| [ row.label, row.landing, row.guide ] }
    # utm_source の表でも名前で出す
    assert_equal %w[X Threads Instagram], %w[x threads instagram].map { |utm| DailyPageVisit.source_label(utm) }
    assert_equal [ [ "x", 7, 9 ], [ "threads", 3, 3 ] ], Funnel.new(@range).top_utm_sources
  end

  test "イベント向けの紹介ページ(/event)も「紹介ページを見た人」に入れ、ページ別と公式アカウントの表では分ける" do
    day = Date.current - 1
    DailyPageVisit.create!(date: day, page: "event", source: "t.co", utm_source: "x", visitors: 5, views: 6)
    DailyPageVisit.create!(date: day, page: "event", source: "internal", visitors: 0, views: 3) # サイト内は人数・回数に入れない
    funnel = Funnel.new(@range)
    assert_equal 105, funnel.landing_visitors
    assert_equal 105, funnel.personal_steps.first.count
    assert_equal 3, funnel.landing_internal_views
    assert_equal [ [ "紹介ページ", "/", 100, 120 ], [ "イベント向けの紹介ページ", "/event", 5, 6 ] ],
                 funnel.landing_page_rows.map { |row| [ row.label, row.path, row.visitors, row.views ] }
    x = funnel.sns_rows.find { |row| row.label == "X" }
    assert_equal [ 0, 5 ], [ x.landing, x.event ]
    assert_includes funnel.top_sources.map(&:first), "t.co"
  end

  test "動画ごと(utm_content): 紹介ページを見た人数(SNS の内訳つき)と、はじめて来たときの印で申し込んだ数" do
    day = Date.current - 1
    DailyPageVisit.create!(date: day, page: "landing", source: "t.co", utm_source: "x", utm_content: "v3", visitors: 5, views: 6)
    DailyPageVisit.create!(date: day, page: "event", source: "threads", utm_source: "threads", utm_content: "v3", visitors: 2, views: 2)
    DailyPageVisit.create!(date: day, page: "landing", source: "internal", utm_source: "x", utm_content: "v3", visitors: 9, views: 9) # サイト内は入れない
    DailyPageVisit.create!(date: day, page: "signup", source: "direct", utm_source: "x", utm_content: "v3", visitors: 4, views: 4) # 紹介ページだけ
    DailyPageVisit.create!(date: Date.current - 40, page: "landing", utm_source: "x", utm_content: "v3", visitors: 99, views: 99) # 期間の外
    DailyPageVisit.create!(date: day, page: "event", source: "instagram.com", utm_source: "instagram", utm_content: "event1", visitors: 3, views: 3)
    @paid.update!(first_touch_source: "x", first_touch_content: "v3")
    @idle.update!(first_touch_source: "threads", first_touch_content: "v3")
    @old.update!(first_touch_source: "x", first_touch_content: "v3") # 期間の前に申し込んだ
    @started.update!(first_touch_source: "x", first_touch_content: "v1") # 見た人は期間の外でも、申し込みがあれば出す
    CorporateApplication.last.update!(first_touch_source: "instagram", first_touch_content: "event1")

    rows = Funnel.new(@range).content_rows
    assert_equal [ [ "v3", 7, [ [ "x", 5 ], [ "threads", 2 ] ], 2, 0 ], [ "event1", 3, [ [ "instagram", 3 ] ], 0, 1 ], [ "v1", 0, [], 1, 0 ] ],
                 rows.map { |row| [ row.content, row.visitors, row.by_source, row.signups, row.applications ] }
  end

  test "1つ前が0なら割合を出さない" do
    steps = Funnel.new((Date.current - 100)..(Date.current - 90)).personal_steps
    assert_equal [ 0, 0, 0, 0, 0, 0 ], steps.map(&:count)
    assert steps.map(&:rate).all?(&:nil?)
  end

  test "今の契約: お試し中に支払いを登録した会社は「お試し中（支払い未登録）」に入れない" do
    Organization.where.not(trial_ends_at: nil).update_all(trial_ends_at: nil)
    trial = signup!("お試し中", created_at: 1.day.ago)
    paid_in_trial = signup!("お試し中に支払い", created_at: 1.day.ago)
    paid_in_trial.update!(stripe_subscription_id: "sub_test_9", subscription_status: "trialing")
    funnel = Funnel.new(@range)
    assert_equal 1, funnel.current_in_trial
    assert_equal 1, funnel.current_paid_personal
    assert trial.in_trial?
  end
end
