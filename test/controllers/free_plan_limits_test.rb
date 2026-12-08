require "test_helper"

# 個人プランのお試しが終わって支払いが無いとき(無料プラン)の上限
class FreePlanLimitsTest < ActionDispatch::IntegrationTest
  setup do
    @organization = organizations(:one)
    @organization.update!(plan: "personal", trial_ends_at: 1.day.ago)
    sign_in_as users(:one)
  end

  def attend!(count)
    count.times.map do |i|
      Staff.create!(name: "出勤#{i}", employee_number: "F#{i}").tap { |s| s.work_histories.create!(work_date: Date.current) }
    end
  end

  test "10人までは出勤にでき、11人目は止まって案内が出る" do
    attend!(9)
    post toggle_attendance_staff_url(staffs(:one))
    assert Staff.attending_on(Date.current).exists?(staffs(:one).id)

    post toggle_attendance_staff_url(staffs(:two))
    assert_equal AttendanceLimit.new(organization: @organization).message, flash[:alert]
    assert_match "1日・1現場10人まで", flash[:alert]
    assert_equal "attendance", flash[:plan_guide]
    follow_redirect!
    assert_select ".plan-guide-flash[data-plan-guide=attendance]", text: /法人プラン（1事業所ごとに月9,800円）なら、出勤の人数に上限はありません。/
    assert_select ".plan-guide-flash", text: /個人プラン/, count: 0
    assert_not Staff.attending_on(Date.current).exists?(staffs(:two).id)
  end

  test "まとめて出勤にするとき、上限を超える人数なら誰も出勤にせず、あと何人までかを出す" do
    attend!(9)
    post attend_staffs_url, params: { staff_ids: [ staffs(:one).id, staffs(:two).id ] }

    assert_match "2人を選びましたが、あと1人までしか出勤にできません", flash[:alert]
    assert_equal 9, Staff.attending_on(Date.current).count
  end

  test "上限に達していても、休みにはできる" do
    attend!(10)
    staff = Staff.attending_on(Date.current).first
    post toggle_attendance_staff_url(staff)
    assert_not Staff.attending_on(Date.current).exists?(staff.id)
  end

  test "CSV の取り込みでは、上限を超える分は名簿にだけ入る" do
    attend!(9)
    csv = Rack::Test::UploadedFile.new(StringIO.new("社員番号,氏名\nC1,一\nC2,二\nC3,三\n"), "text/csv", original_filename: "r.csv")
    post import_staffs_url, params: { file: csv }
    assert_select "input[name='rows[2][name]'][value='三']"
    rows = %w[一 二 三].each_with_index.to_h { |name, i| [ i.to_s, { include: "1", employee_number: "C#{i + 1}", name: } ] }
    post paste_save_staffs_url, params: { attend: "1", rows: }

    assert_equal 3, Staff.where(employee_number: %w[C1 C2 C3]).count
    assert_equal 10, Staff.attending_on(Date.current).count
    assert_match "2人は名簿にだけ入れ", flash[:alert]
  end

  test "エクセルからの貼り付けでも、上限を超える分は名簿にだけ入る" do
    attend!(9)
    rows = %w[一 二 三].each_with_index.to_h { |name, i| [ i.to_s, { include: "1", employee_number: "", name: "貼付#{name}" } ] }
    post paste_save_staffs_url, params: { attend: "1", rows: }

    assert_equal 3, Staff.where("name LIKE ?", "貼付%").count
    assert_equal 10, Staff.attending_on(Date.current).count
    assert_match "2人は名簿にだけ入れ", flash[:alert]
    # 全員が出勤になったと読めないように書く
    assert_equal "3人を登録し、無料プランなので10人まで本日の出勤にしました。", flash[:notice]
  end

  test "11人以上出勤している日は、自動配置と時間割作成が止まる" do
    attend!(11)
    post daily_plan_rotation_url, params: { policy: "standard" }
    assert_match "1日・1現場10人まで", flash[:alert]
    assert_match "すでにある時間割は、今まで通り見たり手動で直したりできます。", flash[:alert]
    assert_equal "attendance", flash[:plan_guide]
    post generate_by_code_rotation_groups_url
    assert_match "1日・1現場10人まで", flash[:alert]
    assert_equal "attendance", flash[:plan_guide]
  end

  test "11人以上出勤している日は、班ごとの時間割の作成も止まり、時間割は作られない" do
    attend!(11)
    group = rotation_groups(:one)
    group.slots_on(Date.current).delete_all
    post generate_schedule_rotation_group_url(group)
    assert_redirected_to rotation_path
    assert_match "出勤を10人までにしてから作成してください", flash[:alert]
    assert_not group.slots_on(Date.current).exists?
  end

  test "10人までなら、班ごとの時間割の作成は止まらない" do
    attend!(10)
    post generate_schedule_rotation_group_url(rotation_groups(:one))
    assert_redirected_to rotation_group_path(rotation_groups(:one))
    assert_no_match(/人までにしてから/, flash[:alert].to_s)
  end

  test "お試し中・法人・上限なしの会社は21人以上を出勤にできる" do
    attend!(20)
    [ { trial_ends_at: 3.days.from_now }, { trial_ends_at: 3.days.from_now, subscription_status: "trialing" },
      { plan: "corporate" }, { plan: "complimentary" } ].each do |attrs|
      @organization.update!(plan: "personal", subscription_status: nil, **attrs)
      assert AttendanceLimit.new(organization: @organization).allows_adding?, attrs.inspect
    end
    post toggle_attendance_staff_url(staffs(:one))
    assert Staff.attending_on(Date.current).exists?(staffs(:one).id)
  end

  test "個人プランでは2つ目の現場を作れない" do
    sites(:two).destroy_with_data!
    post organization_sites_url, params: { site: { name: "2つ目" } }
    assert_match "個人プランで使える現場は1つです。", flash[:alert]
    assert_equal "site", flash[:plan_guide]
    assert_not Site.exists?(name: "2つ目")
  end

  test "個人プランを払っていれば20人まで出勤にでき、21人目は止まって法人プランの案内が出る" do
    @organization.update!(subscription_status: "active")
    attend!(19)
    post toggle_attendance_staff_url(staffs(:one))
    assert Staff.attending_on(Date.current).exists?(staffs(:one).id)

    post toggle_attendance_staff_url(staffs(:two))
    assert_match "個人プランで出勤にできるのは、1日・1現場20人までです。", flash[:alert]
    follow_redirect!
    assert_select ".plan-guide-flash", text: /法人プラン（1事業所ごとに月9,800円）なら、出勤の人数に上限はありません。/
    assert_select ".plan-guide-flash", text: /月500円の個人プランなら/, count: 0
    assert_not Staff.attending_on(Date.current).exists?(staffs(:two).id)
  end

  test "個人プランで21人以上出勤している日は、自動配置が止まり、20人までにするよう出る" do
    @organization.update!(subscription_status: "active")
    attend!(21)
    post daily_plan_rotation_url, params: { policy: "standard" }
    assert_match "出勤を20人までにしてから作成してください", flash[:alert]
    post generate_by_code_rotation_groups_url
    assert_match "出勤を20人までにしてから作成してください", flash[:alert]
  end

  test "プランごとの1日の出勤の上限" do
    {
      { trial_ends_at: 1.day.ago } => 10,
      { trial_ends_at: 1.day.ago, subscription_status: "active" } => 20,
      { trial_ends_at: 1.day.ago, subscription_status: "canceled" } => 10,
      { trial_ends_at: 3.days.from_now } => nil,
      { plan: "corporate" } => nil,
      { plan: "corporate", subscription_status: "canceled" } => nil,
      { plan: "complimentary" } => nil
    }.each do |attrs, limit|
      @organization.update!(plan: "personal", subscription_status: nil, **attrs)
      if limit
        assert_equal limit, @organization.attendance_limit, attrs.inspect
      else
        assert_nil @organization.attendance_limit, attrs.inspect
      end
    end
  end

  test "お試しのあとの個人プランでは、ログインできる人を増やせず、法人プランの案内が出る(お試し中は増やせる)" do
    @organization.update!(trial_ends_at: 3.days.from_now)
    assert_difference("User.count", 1) do
      post organization_users_url, params: { user: { email_address: "trial-boss@example.com", password: "secret-pass-1", role: "manager" } }
    end

    @organization.update!(trial_ends_at: 1.day.ago)
    users(:two).destroy!
    User.find_by!(email_address: "trial-boss@example.com").destroy!
    assert_no_difference("User.count") do
      post organization_users_url, params: { user: { email_address: "boss@example.com", password: "secret-pass-1", role: "manager" } }
    end
    assert_match "個人プランでログインできるのは1人です。", flash[:alert]
    assert_equal "user", flash[:plan_guide]

    get organization_url
    assert_select ".plan-guide[data-plan-guide=user]", text: /法人プランなら、事務所の人や現場の責任者も/
    assert_no_match "追加する", response.body
  end

  test "法人プランなら、現場もログインできる人も増やせる" do
    @organization.update!(plan: "corporate")
    assert_difference("User.count", 1) do
      post organization_users_url, params: { user: { email_address: "boss@example.com", password: "secret-pass-1", role: "manager" } }
    end
    assert_difference("Site.count", 1) { post organization_sites_url, params: { site: { name: "3つ目" } } }
    assert_nil @organization.reload.user_limit
  end
end
