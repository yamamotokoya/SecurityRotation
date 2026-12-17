require "test_helper"

# 勤務を分ける(SiteShift の先頭。2026-12-11)の画面。
# 勤務の編集・現場の登録/会社の設定のガイド・出勤登録の勤務ごとのスイッチ・勤務のタブ・共有リンクの勤務の見出し
class SplitShiftScreensTest < ActionDispatch::IntegrationTest
  setup do
    @site = sites(:one)
    @site.update!(start_time: Time.zone.parse("06:00"), end_time: Time.zone.parse("23:00"))
    WorkHistory.unscoped.delete_all
    # 分けると消える時間割(Site#split_impact)が無い現場から始める(使用中の現場はそのためのテストで作る)
    ScheduleSlot.unscoped.delete_all
  end

  def split!(site = @site)
    Current.set(site:) do
      @early = SiteShift.create!(site:, start_time: Time.zone.parse("06:00"), end_time: Time.zone.parse("15:00"), position: 0)
      @late = SiteShift.create!(site:, start_time: Time.zone.parse("14:00"), end_time: Time.zone.parse("23:00"), position: 1)
    end
  end

  def shift_rows(*rows)
    rows.each_with_index.to_h do |(start_time, end_time, extra), index|
      [ index.to_s, { start_time:, end_time:, auto_name: "1", _destroy: "0" }.merge(extra || {}) ]
    end
  end

  def attend!(staff, shift, date = Date.current)
    Current.set(site: @site) { assert staff.attend_on!(date, shift) }
  end

  def shifts_of(staff, date = Date.current)
    WorkHistory.unscoped.where(site: @site, staff:, work_date: date).pluck(:site_shift_id)
  end

  # ---- 勤務の編集(SiteShiftsController) ----

  test "現場の責任者も、担当の現場の勤務を分けられる。名前は時刻から付く" do
    sign_in_as users(:two)
    get edit_site_shifts_path(@site)
    assert_response :success
    assert_select "h1", "勤務の分け方"
    assert_match "始業から終業まで17時間あります。", response.body
    assert_select "input[type=radio][name='site[split]'][value='0'][checked]"

    patch site_shifts_path(@site), params: { site: { split: "1", site_shifts_attributes: shift_rows(%w[06:00 15:00], %w[14:00 23:00]) } }
    assert_redirected_to edit_site_shifts_path(@site)
    assert_match "勤務を分けました", flash[:notice]
    assert_equal %w[早番 遅番], @site.reload.shift_list.map(&:name)
    assert @site.split_shifts?
  end

  test "担当でない現場・ほかの会社の現場の勤務は開けない" do
    sign_in_as users(:two)
    get edit_site_shifts_path(sites(:two))
    assert_response :not_found
    patch site_shifts_path(sites(:other)), params: { site: { split: "1", site_shifts_attributes: shift_rows(%w[06:00 15:00], %w[14:00 23:00]) } }
    assert_response :not_found
    assert_empty sites(:other).shift_list
  end

  test "管理者は会社の設定から今の現場でない現場も編集でき、会社の設定へ戻る" do
    sign_in_as users(:one)
    patch site_shifts_path(sites(:two)), params: { return_to: organization_path,
                                                    site: { split: "1", site_shifts_attributes: shift_rows(%w[08:00 17:00], [ "22:00", "08:00", { name: "夜", auto_name: "0" } ]) } }
    assert_redirected_to organization_path
    assert_equal %w[日勤 夜], sites(:two).shift_list.map(&:name)
    assert_empty @site.shift_list
  end

  test "勤務が1つだけ・5つ以上では分けない" do
    sign_in_as users(:one)
    patch site_shifts_path(@site), params: { site: { split: "1", site_shifts_attributes: shift_rows(%w[06:00 23:00]) } }
    assert_response :unprocessable_content
    assert_match "勤務を2つ以上にしてください", response.body
    rows = shift_rows(%w[06:00 10:00], %w[10:00 14:00], %w[14:00 18:00], %w[18:00 22:00], %w[22:00 02:00])
    patch site_shifts_path(@site), params: { site: { split: "1", site_shifts_attributes: rows } }
    assert_match "勤務は4つまでです", response.body
    assert_empty @site.shift_list
  end

  test "使用中の現場を分けるときは、確認を通るまで分けず、通ったら分ける前の時間割を消す" do
    Current.set(site: @site) do
      group = rotation_groups(:one)
      ScheduleSlot.create!(rotation_group: group, staff: staffs(:one), post: posts(:one), work_date: Date.current + 1,
                           start_time: Time.zone.parse("09:00"), end_time: Time.zone.parse("10:00"))
    end
    sign_in_as users(:one)
    get edit_site_shifts_path(@site)
    assert_select ".shift-impact-note", text: /これからの時間割が1日分あります/
    assert_select "form[data-site-shifts-impact-slots-value='1']"

    params = { site: { split: "1", site_shifts_attributes: shift_rows(%w[06:00 15:00], %w[14:00 23:00]) } }
    patch site_shifts_path(@site), params: params
    assert_response :unprocessable_content
    assert_match "確認で「OK」を押してください", response.body
    assert_empty @site.shift_list

    patch site_shifts_path(@site), params: params.merge(confirm_clear: "1")
    assert_redirected_to edit_site_shifts_path(@site)
    assert_match "1日分）は消しました", flash[:notice]
    assert @site.split_shifts?
    assert_not ScheduleSlot.unscoped.where(work_date: Date.current + 1).exists?
  end

  test "「分けない」に戻すと勤務が消え、出勤は勤務なしで残る" do
    split!
    attend!(staffs(:one), @early)
    sign_in_as users(:one)
    get edit_site_shifts_path(@site)
    assert_select "input[type=radio][name='site[split]'][value='1'][checked]"
    assert_select ".shift-row", count: 3 # 2行と、足す行のひな形
    assert_select "form[data-site-shifts-was-split-value='true']"

    patch site_shifts_path(@site), params: { site: { split: "0" } }
    assert_match "分けない形に戻しました", flash[:notice]
    assert_empty @site.shift_list
    assert_equal [ nil ], shifts_of(staffs(:one))
  end

  test "名前・時刻・数を変えられる(名前を直した勤務はそのまま、消した勤務は消える)" do
    split!
    sign_in_as users(:one)
    rows = { "0" => { id: @early.id, name: "朝", auto_name: "0", start_time: "06:00", end_time: "15:00", _destroy: "0" },
             "1" => { id: @late.id, start_time: "14:00", end_time: "23:00", auto_name: "1", _destroy: "1" },
             "2" => { start_time: "15:00", end_time: "23:00", auto_name: "1", _destroy: "0" },
             "3" => { start_time: "22:00", end_time: "06:00", auto_name: "1", _destroy: "0" } }
    patch site_shifts_path(@site), params: { site: { split: "1", site_shifts_attributes: rows } }
    assert_equal [ %w[朝 06:00〜15:00], %w[遅番 15:00〜23:00], %w[夜勤 22:00〜翌06:00] ],
                 @site.shift_list.map { |shift| [ shift.name, shift.hours_label ] }
  end

  test "上の設定▾から勤務の分け方を開ける" do
    sign_in_as users(:two)
    get staffs_path
    assert_select ".nav-settings-panel a[href=?]", edit_site_shifts_path(@site), text: "勤務の分け方"
  end

  # ---- 現場の登録・会社の設定のガイド ----

  test "現場の登録で勤務を分けて作れる。ガイドの文が出る" do
    organization = Organization.create!(name: Organization::UNNAMED, plan: "personal", trial_ends_at: 14.days.from_now)
    user = User.create!(organization:, email_address: "split-setup@example.com", password: "password123", role: "admin")
    sign_in_as user, site: nil
    get new_site_setup_path
    assert_response :success
    assert_select "form[data-controller='site-shifts']"
    assert_match "勤務を分けますか？", response.body
    assert_match "（例：日勤・夜勤、早番・遅番）", response.body
    assert_select "input[type=radio][name='site[split]']", count: 2

    post site_setup_path, params: { site: { name: "駅前", start_time: "07:00", end_time: "22:00", split: "1",
                                            site_shifts_attributes: shift_rows(%w[07:00 15:00], %w[14:00 22:00]) } }
    site = organization.sites.find_by!(name: "駅前")
    assert_equal %w[早番 遅番], site.shift_list.map(&:name)
    assert_match "勤務を2つに分けました", flash[:notice]
  end

  test "現場の登録で勤務が足りなければ、現場も作らない" do
    organization = Organization.create!(name: Organization::UNNAMED, plan: "personal", trial_ends_at: 14.days.from_now)
    user = User.create!(organization:, email_address: "split-setup2@example.com", password: "password123", role: "admin")
    sign_in_as user, site: nil
    post site_setup_path, params: { site: { name: "駅前", start_time: "07:00", end_time: "22:00", split: "1",
                                            site_shifts_attributes: shift_rows(%w[07:00 22:00]) } }
    assert_response :unprocessable_content
    assert_match "勤務を2つ以上にしてください", response.body
    assert_not organization.sites.exists?
  end

  test "会社の設定: 分けていない現場の行にガイドと「勤務を分ける」、分けた現場の行に勤務と［勤務を変える］" do
    split!(sites(:two))
    sign_in_as users(:one)
    get organization_path
    assert_select "form[action=?][data-controller='site-shifts']", organization_site_path(@site)
    assert_select "a[href=?]", edit_site_shifts_path(@site, return_to: organization_path), text: "勤務を分ける"
    assert_select "form[action=?][data-controller]", organization_site_path(sites(:two)), count: 0
    assert_select ".site-shift-line", text: /早番 06:00〜15:00・遅番 14:00〜23:00/
    assert_select "a[href=?]", edit_site_shifts_path(sites(:two), return_to: organization_path), text: "勤務を変える"
  end

  test "会社の設定の現場の行から、始業・終業と一緒に勤務を分けられる" do
    sign_in_as users(:one)
    patch organization_site_path(@site), params: { site: { name: "現場1", start_time: "07:00", end_time: "22:00", split: "1",
                                                           site_shifts_attributes: shift_rows(%w[07:00 15:00], %w[14:00 22:00]) } }
    assert_redirected_to organization_path
    assert_match "勤務を分けました", flash[:notice]
    assert_equal %w[早番 遅番], @site.shift_list.map(&:name)
  end

  test "会社の設定で始業・終業だけを変えたときは、勤務に触らない" do
    split!
    sign_in_as users(:one)
    patch organization_site_path(@site), params: { site: { name: "現場1", start_time: "07:00", end_time: "22:00" } }
    assert_equal 2, @site.shift_list.size
  end

  # ---- 出勤登録 ----

  test "分けていない現場の出勤登録は今までどおり" do
    sign_in_as users(:one)
    get staffs_path
    assert_select ".shift-totals", count: 0
    assert_select ".shift-switch", count: 0
    assert_select ".day-switch", minimum: 1
  end

  test "分けた現場の出勤登録: 勤務ごとの人数と合計、1人ずつ勤務ごとのスイッチ" do
    split!
    Current.set(site: @site) { @night = SiteShift.create!(site: @site, start_time: Time.zone.parse("23:00"), end_time: Time.zone.parse("05:00"), position: 2) }
    attend!(staffs(:one), @early)
    attend!(staffs(:two), @early)
    attend!(staffs(:two), @night)
    sign_in_as users(:one)
    get staffs_path
    assert_select ".shift-total", count: 4
    assert_select ".shift-total-name", text: "早番"
    assert_select ".shift-total-hours", text: "06:00〜15:00"
    assert_select ".shift-total", text: /早番.*出勤\s*2人/m
    assert_select ".shift-total-sum", text: /合計.*出勤\s*2人/m
    assert_select ".shift-total-sum", text: /2つの勤務に入る人も1人と数えます/
    assert_select ".day-switch", count: 0
    assert_select "##{ActionView::RecordIdentifier.dom_id(staffs(:two))} .shift-switch.is-on", count: 2
    assert_select "##{ActionView::RecordIdentifier.dom_id(staffs(:one))} .shift-switch[aria-checked='false']", count: 2
    assert_select "#bulk-attend-form select[name=site_shift_id] option", count: 3
  end

  test "勤務のスイッチで付ける・外す。同じ人が2つの勤務に入ってよい" do
    split!
    sign_in_as users(:one)
    patch attendance_staff_path(staffs(:one)), params: { site_shift_id: @early.id, on: "1" }, headers: { "Referer" => staffs_url }
    assert_redirected_to staffs_url
    assert_match "早番に『出勤』にしました", flash[:notice]
    Current.set(site: @site) { @night = SiteShift.create!(site: @site, start_time: Time.zone.parse("22:00"), end_time: Time.zone.parse("06:00"), position: 2) }
    patch attendance_staff_path(staffs(:one)), params: { site_shift_id: @night.id, on: "1" }
    assert_equal [ @early.id, @night.id ].sort, shifts_of(staffs(:one)).sort
    assert_match "合わせて17時間", flash[:alert], "13時間を超えたら知らせる(止めない)"

    get staffs_path
    assert_select "##{ActionView::RecordIdentifier.dom_id(staffs(:one))} .attendance-row-note.is-warn", text: /17時間/

    patch attendance_staff_path(staffs(:one)), params: { site_shift_id: @early.id, on: "0" }
    assert_match "早番を『休み』にしました", flash[:notice]
    assert_equal [ @night.id ], shifts_of(staffs(:one))
  end

  test "時間が重なる勤務は付けられず、その人の行に理由を出す" do
    split!
    attend!(staffs(:one), @early)
    sign_in_as users(:one)
    patch attendance_staff_path(staffs(:one)), params: { site_shift_id: @late.id, on: "1" }, headers: { "Referer" => staffs_url }
    assert_match "時間が重なる勤務には入れられません", flash[:alert]
    follow_redirect!
    assert_select "##{ActionView::RecordIdentifier.dom_id(staffs(:one))} .attendance-row-note.is-error", text: /早番（06:00〜15:00）に出勤/
    assert_equal [ @early.id ], shifts_of(staffs(:one))
  end

  test "ほかの現場の勤務・分けていない現場では勤務のスイッチは使えない" do
    split!(sites(:two))
    sign_in_as users(:one)
    patch attendance_staff_path(staffs(:one)), params: { site_shift_id: @early.id, on: "1" }
    assert_match "勤務を選んでください", flash[:alert]
    assert_empty shifts_of(staffs(:one))
  end

  test "分けた現場では、1人のスイッチ(出勤・休み)は勤務のスイッチへ案内する" do
    split!
    sign_in_as users(:one)
    post toggle_attendance_staff_path(staffs(:one))
    assert_match "勤務ごとのスイッチ", flash[:alert]
    assert_empty shifts_of(staffs(:one))
  end

  test "無料プランの上限は勤務を合わせた人数。もう出勤の人はほかの勤務にも付けられる" do
    split!
    sites(:one).organization.update!(plan: "personal", trial_ends_at: 1.day.ago, subscription_status: nil)
    extra = Array.new(Organization::FREE_ATTENDANCE_LIMIT - 1) do |i|
      Staff.create!(name: "上限#{i}", staff_type: "アルバイト").tap { |staff| Current.set(site: @site) { staff.join_current_site! } }
    end
    attend!(staffs(:one), @early)
    extra.each { |staff| attend!(staff, @early) }
    sign_in_as users(:one)
    patch attendance_staff_path(staffs(:two)), params: { site_shift_id: @late.id, on: "1" }
    assert_match "無料プラン", flash[:alert]
    assert_empty shifts_of(staffs(:two))
    Current.set(site: @site) { @night = SiteShift.create!(site: @site, start_time: Time.zone.parse("23:00"), end_time: Time.zone.parse("05:00"), position: 2) }
    patch attendance_staff_path(staffs(:one)), params: { site_shift_id: @night.id, on: "1" }
    assert_includes shifts_of(staffs(:one)), @night.id
  end

  test "まとめて出勤は、選んだ勤務に付ける" do
    split!
    sign_in_as users(:one)
    post attend_staffs_path, params: { site_shift_id: @late.id, staff_ids: [ staffs(:one).id, staffs(:two).id ] }
    assert_match "遅番に『出勤』にしました", flash[:notice]
    assert_equal [ @late.id ], shifts_of(staffs(:one))
    assert_equal [ @late.id ], shifts_of(staffs(:two))
  end

  test "前の日と同じ人は勤務も写す。前の日が分ける前の人は出勤にせず知らせる" do
    split!
    yesterday = Date.current - 1
    attend!(staffs(:one), @late, yesterday)
    WorkHistory.create!(site: @site, staff: staffs(:two), work_date: yesterday) # 分ける前の出勤
    sign_in_as users(:one)
    get staffs_path
    assert_select ".previous-attendance", text: /1人.*同じ勤務で/m
    assert_select ".previous-attendance-undecided", text: /1人は勤務が決まっていない/

    post attend_previous_staffs_path
    assert_equal [ @late.id ], shifts_of(staffs(:one))
    assert_empty shifts_of(staffs(:two))
    assert_match "同じ勤務で1人を", flash[:notice]
    assert_match "1人は勤務が決まっていないので、スイッチで選んでください。", flash[:notice]
  end

  test "前の日が全員分ける前なら、出勤にせず勤務を選ぶよう知らせる" do
    split!
    WorkHistory.create!(site: @site, staff: staffs(:two), work_date: Date.current - 1)
    sign_in_as users(:one)
    post attend_previous_staffs_path
    assert_match "1人は勤務が決まっていないので", flash[:alert]
    assert_empty shifts_of(staffs(:two))
  end

  test "分けた現場で名簿を貼り付けて登録しても、出勤にはしない" do
    split!
    sign_in_as users(:one)
    post paste_confirm_staffs_path, params: { roster_text: "新人 太郎" }
    assert_match "勤務を分けた現場なので、出勤にはしません", response.body
    post paste_save_staffs_path, params: { attend: "1", rows: { "0" => { include: "1", name: "新人 太郎" } } }
    staff = Staff.find_by!(name: "新人 太郎")
    assert_empty shifts_of(staff)
    assert_match "出勤にはしていません", flash[:notice]
  end

  # ---- 勤務のタブ ----

  test "分けた現場だけ、配置の画面と時間割の画面に勤務のタブを出し、選んだ勤務を覚える" do
    sign_in_as users(:one)
    get rotation_path
    assert_select ".shift-tabs", count: 0

    split!
    get rotation_path(shift: @late.id)
    assert_select ".shift-tab", count: 2
    assert_select ".shift-tab.is-current", text: /遅番/
    assert_select ".shift-tabs-note", text: /今は遅番（14:00〜23:00）/
    get board_rotation_groups_path
    assert_select ".shift-tab.is-current", text: /遅番/, message: "選んだ勤務はセッションに覚える"
    get board_rotation_groups_path(shift: @early.id)
    assert_select ".shift-tab.is-current", text: /早番/
  end

  test "ほかの現場の勤務の ID を渡しても使わない" do
    split!(sites(:two))
    other = @early
    split!
    sign_in_as users(:one)
    get rotation_path(shift: other.id)
    assert_response :success
    assert_select ".shift-tab.is-current", count: 1
    assert_select ".shift-tab.is-current .shift-tab-name", text: /早番|遅番/
  end

  test "配置から時間割まで作ると、勤務ごとに作り、足りない勤務を勤務の名前つきで知らせる" do
    split!
    Current.set(site: @site) { posts(:one).update!(base_post: true); posts(:two).update!(base_post: true) }
    attend!(staffs(:one), @early)
    attend!(staffs(:two), @early)
    sign_in_as users(:one)
    post daily_plan_rotation_path
    assert_redirected_to board_rotation_groups_path
    assert_match "遅番: 配置場所か出勤者が無いので、作っていません。", flash[:alert]
    assert RotationGroup.unscoped.where(site: @site, site_shift_id: @early.id).exists?
  end

  # ---- 日の行(共有リンク)・共有リンクの勤務の見出し ----

  test "共有リンクは日の行に1つ。勤務のタブを変えても同じリンク" do
    split!
    sign_in_as users(:one)
    get board_rotation_groups_path(shift: @early.id)
    post share_link_path
    token = WorkDay.find_day_row(Date.current).share_token
    assert token.present?
    assert_not WorkDay.unscoped.where(site: @site).where.not(site_shift_id: nil).where.not(share_token: nil).exists?
    get board_rotation_groups_path(shift: @late.id)
    assert_select "#share-url[value=?]", shared_schedule_url(token)
  end

  test "共有リンクの画面は、勤務ごとの見出しで表を分ける" do
    split!
    Current.set(site: @site) { posts(:one).update!(base_post: true); posts(:two).update!(base_post: true) }
    attend!(staffs(:one), @early)
    attend!(staffs(:two), @late)
    Current.set(site: @site) do
      Current.work_date = Date.current
      DailyPlanBuilder.new(date: Date.current).call
    end
    token = Current.set(site: @site) { WorkDay.day_row(Date.current).tap(&:issue_share_token!).share_token }
    get shared_schedule_path(token)
    assert_response :success
    heads = css_select(".shared-shift-head").map { |h| h.text.squish }
    assert_equal [ "早番 06:00〜15:00", "遅番 14:00〜23:00" ], heads
  end

  test "休憩回しの範囲を変えたら、その日の全部の行(日の行と勤務の行)に印を付ける" do
    split!
    rows = Current.set(site: @site) do
      [ nil, @early, @late ].map { |shift| Current.set(site_shift: shift) { WorkDay.for(Date.current) } }
    end
    rows.each { |row| row.update!(standby_groups: { "1" => [ 1 ] }) }
    sign_in_as users(:one)
    patch relief_setting_path, params: { shared_relief: "0" }
    assert rows.all? { |row| row.reload.standby_groups == {} }
  end

  # 本番(2026-12-18): 早番 09:30〜15:00・遅番 15:00〜20:00。早番のタブのままローテーションを作ったら、早番の時間割が 20:00 まで作られた
  test "早番のタブでローテーションを作っても、早番の時間割は早番の終わりまで。遅番は遅番の時刻で作る" do
    @site.update!(start_time: Time.zone.parse("09:30"), end_time: Time.zone.parse("20:00"))
    early, late = Current.set(site: @site) do
      Post.update_all(base_post: false)
      [ SiteShift.create!(site: @site, start_time: Time.zone.parse("09:30"), end_time: Time.zone.parse("15:00"), position: 0),
        SiteShift.create!(site: @site, start_time: Time.zone.parse("15:00"), end_time: Time.zone.parse("20:00"), position: 1) ]
    end
    sign_in_as users(:one)
    get rotation_path(shift: early.id)
    post posts_path, params: { post: { name: "入口", rotation_type: "single_post", base_post: "1", required_count: 1 } }
    post posts_path, params: { post: { name: "出口", rotation_type: "single_post", base_post: "1", required_count: 1 } }
    gate_ids = Current.set(site: @site) { Post.where(name: %w[入口 出口]).ids }
    post rotation_groups_path, params: { rotation_group: { name: "門", start_time: "09:30", end_time: "20:00", slot_duration_minutes: 30, post_ids: gate_ids } }
    staffs = Current.set(site: @site) { %w[早一 早二 早三 遅一 遅二 遅三].map { |name| Staff.create!(name:, staff_type: "アルバイト") } }
    staffs.first(3).each { |staff| attend!(staff, early) }
    staffs.last(3).each { |staff| attend!(staff, late) }

    ends_of = lambda do |shift|
      groups = RotationGroup.unscoped.where(site: @site, site_shift_id: shift.id).select(:id)
      ScheduleSlot.unscoped.where(rotation_group_id: groups, work_date: Date.current).map { |slot| slot.end_time.strftime("%H:%M") }
    end
    post daily_plan_rotation_path
    assert_equal "15:00", ends_of.(early).max, "出勤登録から全部の勤務を作ったとき"
    assert_equal "20:00", ends_of.(late).max

    patch relief_setting_path, params: { shared_relief: "0" }
    post daily_plan_rotation_path, params: { shift: early.id }
    assert_equal "15:00", ends_of.(early).max, "配置の画面の早番のタブで作り直したとき"
    assert_equal "09:30〜15:00", RotationGroup.unscoped.find_by(site: @site, site_shift_id: early.id, name: "門").hours_label
  end
end
