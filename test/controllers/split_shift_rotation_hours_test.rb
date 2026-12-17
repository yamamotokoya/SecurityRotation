require "test_helper"

# 勤務を分けた現場のローテーションの時間の見せ方(2026-12-17)。
# 写しの時刻は勤務の時刻なので、一覧は1日全体で見せ、編集の画面では時刻の欄を出さない
class SplitShiftRotationHoursTest < ActionDispatch::IntegrationTest
  setup do
    @site = sites(:one)
    @site.update!(start_time: Time.zone.parse("09:30"), end_time: Time.zone.parse("20:00"))
    Current.set(site: @site) do
      @early = SiteShift.create!(site: @site, start_time: Time.zone.parse("09:30"), end_time: Time.zone.parse("15:00"), position: 0)
      @late = SiteShift.create!(site: @site, start_time: Time.zone.parse("15:00"), end_time: Time.zone.parse("20:00"), position: 1)
    end
    sign_in_as users(:one)
  end

  def copy!(shift, name, type = "multi_post")
    RotationGroup.unscoped.create!(site: @site, site_shift: shift, name:, rotation_type: type,
                                   start_time: "09:00", end_time: "10:00", slot_duration_minutes: 30)
  end

  test "一覧は、早番のタブでも1日全体の時間と勤務ごとの時刻を出す" do
    copy!(@early, "正門・受付")
    copy!(@late, "正門・受付")
    get rotation_groups_path(shift: @early.id)
    assert_response :success
    assert_select "td[data-label='時間設定']", text: /09:30〜20:00/
    assert_select ".group-shift-hours", text: "早番 09:30〜15:00 30分ごと"
    assert_select ".group-shift-hours", text: "遅番 15:00〜20:00 30分ごと"
  end

  test "写しの編集では時刻の欄を出さず、勤務ごとの欄に交代の間隔を出し、勤務の時刻と変える場所を書く" do
    group = copy!(@early, "正門・受付")
    late = copy!(@late, "正門・受付")
    get edit_rotation_group_path(group)
    assert_response :success
    assert_select "input[name='rotation_group[start_time]']", count: 0
    assert_select "input[name='rotation_group[end_time]']", count: 0
    assert_select "input[name='shifts[#{@early.id}][slot_duration_minutes]']"
    assert_select "input[name='shifts[#{late.site_shift_id}][slot_duration_minutes]']"
    assert_select ".shift-hours-note", text: /時刻は勤務の時刻（早番 09:30〜15:00・遅番 15:00〜20:00）/
    assert_select ".shift-hours-note a[href=?]", edit_site_shifts_path(@site)
  end

  test "交代ありの配置の写しの［時間の編集］は交代の間隔だけ変え、送られた時刻は変えていないと知らせる" do
    group = copy!(@early, "正門", "single_post")
    patch rotation_group_path(group), params: { rotation_group: { start_time: "09:30", end_time: "20:00", slot_duration_minutes: 20 } }
    group.reload
    assert_equal 20, group.slot_duration_minutes
    assert_equal "09:30〜15:00", group.hours_label
    assert_match "「正門」の交代の間隔を更新しました。", flash[:notice]
    assert_match "開始・終了の時刻は変えていません", flash[:alert]
  end

  test "勤務と同じ時刻が送られてきたときは知らせない" do
    group = copy!(@early, "正門", "single_post")
    patch rotation_group_path(group), params: { rotation_group: { start_time: "09:30", end_time: "15:00", slot_duration_minutes: 20 } }
    assert_nil flash[:alert]
  end

  test "分けていない現場の編集は今までどおり時刻の欄を出す" do
    SiteShift.unscoped.where(site_id: @site.id).delete_all
    group = RotationGroup.unscoped.create!(site: @site, name: "正門", rotation_type: "single_post",
                                           start_time: "09:00", end_time: "17:00", slot_duration_minutes: 30)
    get edit_rotation_group_path(group)
    assert_select "input[name='rotation_group[start_time]']"
    assert_select ".shift-hours-note", count: 0
  end
  test "早番のタブを開いたままローテーションを作っても、元と全部の勤務の写しがフォームの交代の間隔・基本の印で作られる" do
    gate, east = Current.set(site: @site) { [ Post.create!(name: "写し試し正門", rotation_type: "single_post"), Post.create!(name: "写し試し東口", rotation_type: "single_post") ] }
    get rotation_groups_path(shift: @early.id)
    post rotation_groups_path, params: { rotation_group: { name: "写し試しまわり", slot_duration_minutes: 40, base_rotation: "1",
                                                           post_ids: [ gate.id, east.id ] } }
    assert_redirected_to rotation_groups_path

    rows = RotationGroup.unscoped.where(site_id: @site.id, name: "写し試しまわり").to_a
    assert_equal [ nil, @early.id, @late.id ].map(&:to_s).sort, rows.map { |g| g.site_shift_id.to_s }.sort
    assert rows.all? { |g| g.slot_duration_minutes == 40 && g.base_rotation? }, rows.map { |g| [ g.site_shift_id, g.slot_duration_minutes, g.base_rotation ] }.inspect
    assert_equal "15:00〜20:00", rows.find { |g| g.site_shift_id == @late.id }.hours_label
  end
  test "写しの編集では、交代の間隔が勤務ごとだと書く(ほかの勤務にそろうとは書かない)" do
    group = copy!(@early, "正門・受付")
    copy!(@late, "正門・受付")
    get edit_rotation_group_path(group)
    assert_select ".shift-hours-note", text: /交代の間隔・回る配置場所・ローテーション順は勤務ごとに決めます/
    assert_select ".shift-hours-note", text: /ほかの勤務にもそろいます/, count: 0
  end

  test "交代ありの配置の写しの［時間の編集］は、交代の間隔がほかの勤務にもそろうと書く" do
    group = copy!(@early, "正門", "single_post")
    copy!(@late, "正門", "single_post")
    get edit_rotation_group_path(group)
    assert_select ".shift-hours-note", text: /交代の間隔は、ほかの勤務にもそろいます/
  end

  test "写しのローテーション順の画面は、どの勤務のぶんかを書く" do
    gate, east = Current.set(site: @site) do
      [ Post.create!(name: "順試し正門", rotation_type: "multi_post", rotation_group_code: "順試し"),
        Post.create!(name: "順試し東口", rotation_type: "multi_post", rotation_group_code: "順試し") ]
    end
    group = copy!(@late, "順試し")
    group.post_ids = [ gate.id, east.id ]
    get edit_sequence_rotation_group_path(group)
    assert_response :success
    assert_select ".shift-sequence-note", text: /遅番（15:00〜20:00）のローテーション順です/
  end
end
