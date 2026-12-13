require "test_helper"

# 勤務を分けた現場(SiteShift の先頭)で、配置場所・ローテーションを編集・削除しても、
# 勤務ごとの時間割(写しのコマ)が消えず、その勤務の人だけで作り直されること
class SplitShiftPostsTest < ActionDispatch::IntegrationTest
  setup do
    @site = sites(:one)
    @day = Date.current
    WorkHistory.unscoped.delete_all
    ScheduleSlot.unscoped.delete_all
    Current.set(site: @site, work_date: @day) do
      Site.update_all(shared_relief: true)
      @site.update!(start_time: Time.zone.parse("06:00"), end_time: Time.zone.parse("23:00"))
      @early = SiteShift.create!(start_time: Time.zone.parse("06:00"), end_time: Time.zone.parse("15:00"), position: 0)
      @late = SiteShift.create!(start_time: Time.zone.parse("14:00"), end_time: Time.zone.parse("23:00"), position: 1)
      RotationGroup.create!(name: "東まわり", rotation_type: "multi_post", start_time: Time.zone.parse("06:00"),
                            end_time: Time.zone.parse("23:00"), slot_duration_minutes: 60, site_shift: nil)
      @gate = Post.create!(name: "正門", rotation_type: "multi_post", rotation_group_code: "東まわり", base_post: true)
      @east = Post.create!(name: "東口", rotation_type: "multi_post", rotation_group_code: "東まわり", base_post: true)
      @dock = Post.create!(name: "搬入口", rotation_type: "single_post", base_post: true)
      @early_staffs = %w[早川 早田 早見 早瀬].map { |name| attend(name, @early) }
      @late_staffs = %w[遅野 遅沢 遅塚 遅林].map { |name| attend(name, @late) }
      assert_equal :created, DailyPlanBuilder.new(date: @day).call.status
    end
    @copy_count = copies.count
    sign_in_as users(:one)
  end

  def attend(name, shift)
    Staff.create!(name:, staff_type: "アルバイト").tap { |staff| assert staff.attend_on!(@day, shift) }
  end

  def copies(shift = nil)
    scope = RotationGroup.unscoped.where(site_id: @site.id).where.not(site_shift_id: nil)
    shift ? scope.where(site_shift_id: shift.id) : scope
  end

  def slots_of(shift) = ScheduleSlot.unscoped.where(rotation_group_id: copies(shift).select(:id), work_date: @day)

  def assert_each_shift_keeps_its_staff
    assert slots_of(@early).exists?, "早番の時間割が残る"
    assert slots_of(@late).exists?, "遅番の時間割が残る"
    assert_empty slots_of(@early).where.not(staff_id: nil).distinct.pluck(:staff_id) - @early_staffs.map(&:id), "早番の時間割には早番の人だけ"
    assert_empty slots_of(@late).where.not(staff_id: nil).distinct.pluck(:staff_id) - @late_staffs.map(&:id), "遅番の時間割には遅番の人だけ"
  end

  test "分けた現場で配置場所を編集して保存しても、勤務ごとの時間割と写しは消えない" do
    before = { early: slots_of(@early).count, late: slots_of(@late).count }

    patch post_path(@dock), params: { post: { name: "搬入口", staff_guide: "台車に気をつける" } }
    assert_redirected_to manage_posts_path

    assert_equal @copy_count, copies.count
    assert_equal before, { early: slots_of(@early).count, late: slots_of(@late).count }
    assert_each_shift_keeps_its_staff
    assert_equal 1, RotationGroupPost.unscoped.where(post_id: @dock.id, rotation_group_id: copies(@early).select(:id)).count
    assert_equal 1, RotationGroupPost.unscoped.where(post_id: @dock.id, rotation_group_id: copies(@late).select(:id)).count
  end

  test "分けた現場で配置場所をローテーションから交代ありの配置へ移すと、どの勤務でも移り、勤務の時刻で作り直す" do
    patch post_path(@east), params: { post: { rotation_type: "single_post" } }

    [ @early, @late ].each do |shift|
      own = copies(shift).find_by(name: "東口")
      assert own, "#{shift.name}にも交代ありの配置の写しができる"
      assert_equal shift.hours_label, own.hours_label
      assert_not RotationGroupPost.unscoped.exists?(post_id: @east.id, rotation_group_id: copies(shift).where(name: "東まわり").select(:id))
    end
    assert_each_shift_keeps_its_staff
  end

  test "分けた現場で配置場所を消すと、勤務ごとに、その勤務の人だけで時間割を作り直す" do
    delete post_path(@gate)
    assert_redirected_to manage_posts_url

    assert_each_shift_keeps_its_staff
    assert_not ScheduleSlot.unscoped.where(post_id: @gate.id).exists?
    assert copies(@early).exists?(name: "東まわり")
    assert copies(@late).exists?(name: "東まわり")
  end

  test "分けた現場でローテーションを編集すると、ほかの勤務の写しも名前がそろい、時間割が残る" do
    group = copies(@early).find_by(name: "東まわり")
    patch rotation_group_path(group, shift: @early.id),
          params: { rotation_group: { name: "東回り", slot_duration_minutes: 60, post_ids: [ @gate.id, @east.id ] } }

    assert_equal [ "東回り" ], copies.where(rotation_type: "multi_post").distinct.pluck(:name)
    late_copy = copies(@late).find_by(name: "東回り")
    assert_equal [ @east.id, @gate.id ].sort, late_copy.post_ids.sort
    assert_equal @copy_count, copies.count
    assert_each_shift_keeps_its_staff
  end

  test "分けた現場でローテーションを消すと、配置場所はどの勤務でも勤務の時刻の交代ありの配置になる" do
    group = copies(@early).find_by(name: "東まわり")
    delete rotation_group_path(group, shift: @early.id)

    assert_not RotationGroup.unscoped.where(site_id: @site.id, name: "東まわり").exists?, "ほかの勤務の写し・元も消す"
    [ @early, @late ].each do |shift|
      [ @gate, @east ].each do |post|
        own = copies(shift).find_by(name: post.name)
        assert own, "#{shift.name}の#{post.name}"
        assert_equal shift.hours_label, own.hours_label
        assert_includes own.post_ids, post.id
      end
    end
  end

  test "休憩回しの範囲を変えたとき、時間割があるかはその日の全部の勤務で見る" do
    Current.set(site: @site) { ScheduleSlot.where(rotation_group_id: copies(@early).select(:id)).delete_all }
    assert slots_of(@late).exists?
    patch relief_setting_path(shift: @early.id), params: { shared_relief: "0" }

    early_row = Current.set(site: @site, site_shift: @early) { WorkDay.for(@day) }
    assert early_row.schedule_outdated?, "遅番に時間割があれば、早番のタブから変えても印を付ける"
  end
end
