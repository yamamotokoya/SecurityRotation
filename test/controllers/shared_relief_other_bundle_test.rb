require "test_helper"

# 全体の休憩回しの人は、今見ている班が入っているまとまりの記録だけから出す(SharedReliefScheduler.shared_reliever_ids の group_ids)。
# 本番で 2026-12-23: 勤務を分けた現場で、遅番は「全体で回す」で作った記録が残ったまま、早番を「ローテーションごと」に
# 切り替えて作り直すと、早番と遅番の両方に出る人が、早番の時間割の右端に「全体の休憩回し」として出ていた
class SharedReliefOtherBundleTest < ActionDispatch::IntegrationTest
  setup do
    ScheduleSlot.delete_all
    @date = Date.current
    sign_in_as users(:one)
  end

  def active_post(name, type, code: nil)
    Post.create!(name:, rotation_type: type, rotation_group_code: code, required_count: 1)
      .tap { |post| post.post_activations.create!(active_date: @date) }
  end

  test "ほかのまとまり(ほかの勤務)の記録の休憩回しの人は、ローテーションごとで作った時間割に「全体の休憩回し」として出ない" do
    sites(:one).update!(shared_relief: false)
    %w[循環1 循環2].each { |name| active_post(name, "multi_post", code: "循環") }
    staffs = 3.times.map { |i| Staff.create!(name: "回す#{i + 1}").tap { |s| s.work_histories.create!(work_date: @date) } }
    post generate_by_code_rotation_groups_url
    group = RotationGroup.find_by!(name: "循環")
    assert ScheduleSlot.where(rotation_group: group, work_date: @date).exists?

    # ほかの勤務の班(ここでは時間割を作っていない別の班)の「全体で回す」の記録。同じ人が休憩回しに入っている
    other = RotationGroup.create!(name: "遅番の循環")
    SharedReliefScheduler.save!(sites(:one).id, @date,
                                { "shared" => [ { "group_ids" => [ other.id ], "regulars" => {}, "reliever_ids" => staffs.map(&:id) } ] })

    get board_rotation_groups_url(view: "person")
    assert_response :success
    assert_not_includes response.body, "全体の休憩回し"
    staffs.each { |s| assert_select ".person-staff-name", text: s.name }

    get board_rotation_groups_url(view: "place")
    assert_response :success
    assert_select ".place-relief-mark", count: 0

    assert_equal Set.new, SharedReliefScheduler.shared_reliever_ids(sites(:one).id, @date, group_ids: [ group.id ])
    assert_equal staffs.map(&:id).to_set, SharedReliefScheduler.shared_reliever_ids(sites(:one).id, @date, group_ids: [ other.id ])
  end
end
