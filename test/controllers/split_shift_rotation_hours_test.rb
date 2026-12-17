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
    assert_select ".group-shift-hours", text: "（早番 09:30〜15:00・遅番 15:00〜20:00）"
  end

  test "写しの編集では時刻の欄を出さず、勤務の時刻と変える場所を書く" do
    group = copy!(@early, "正門・受付")
    copy!(@late, "正門・受付")
    get edit_rotation_group_path(group)
    assert_response :success
    assert_select "input[name='rotation_group[start_time]']", count: 0
    assert_select "input[name='rotation_group[end_time]']", count: 0
    assert_select "input[name='rotation_group[slot_duration_minutes]']"
    assert_select ".shift-hours-note", text: /時刻は勤務の時刻です（早番 09:30〜15:00）/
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
end
