require "test_helper"

# 人ごとの表の「重なり」は、本当の二重配置(同じ人が同じ時間に2か所)だけに出す。
# 班をまたぐ休憩回しで実際に時間割を作り、休憩回しの人が自分の班の表とほかの班の表の両方に
# 関わっても、正しい時間割では「重なり」が1件も出ないことを確かめる
class PersonBoardReliefTest < ActionDispatch::IntegrationTest
  setup do
    ScheduleSlot.delete_all # fixture のコマは除いて見る
    @date = Date.current
    @staffs = []
    sign_in_as users(:one)
  end

  def active_post(name, type, code: nil)
    Post.create!(name:, rotation_type: type, rotation_group_code: code, required_count: 1)
      .tap { |post| post.post_activations.create!(active_date: @date) }
  end

  def staff(name)
    Staff.create!(name:).tap do |s|
      s.work_histories.create!(work_date: @date)
      @staffs << s
    end
  end

  def slots = ScheduleSlot.where(work_date: @date, staff_id: @staffs.map(&:id)).to_a

  # 作った時間割そのものに二重配置が無い(同じ人が同じ時間に2つのコマ)ことを先に確かめる
  def assert_no_real_double_booking
    double = slots.group_by(&:staff_id).values.flat_map do |list|
      list.combination(2).select { |a, b| a.start_minute < b.end_minute && b.start_minute < a.end_minute }
    end
    assert_empty double, "時間割そのものに二重配置が無い"
  end

  def assert_no_overlap_on_person_board
    get board_rotation_groups_url(view: "person")
    assert_response :success
    assert_select ".person-table"
    assert_select ".person-cell-overlap", count: 0
    assert_select "#caution-overlaps", count: 0
  end

  test "① 班をまたぐ休憩回し(現場の設定がオン)で作った時間割では、「重なり」が出ない" do
    sites(:one).update!(shared_relief: true)
    active_post("単独A", "single_post")
    active_post("単独B", "single_post")
    %w[循環1 循環2 循環3].each { |name| active_post(name, "multi_post", code: "循環") }
    8.times { |i| staff("共有#{i + 1}") }

    RotationScheduleGenerator.call_grouped_by_code(date: @date)
    record = SharedReliefScheduler.shared_records(sites(:one).id, @date).first
    assert_equal 3, record["group_ids"].size, "3つの班で休憩回しを共有している"
    # 休憩回しの人は、自分の班ではないほかの班の表にもコマがある
    reliever_groups = slots.select { |s| record["reliever_ids"].include?(s.staff_id) }.group_by(&:staff_id).values.map { |l| l.map(&:rotation_group_id).uniq.size }
    assert reliever_groups.any? { |n| n > 1 }, "休憩回しの人が2つ以上の班の表に出る"

    assert_no_real_double_booking
    assert_no_overlap_on_person_board
  end

  test "② 「配置場所は固定」の班が2つあり、休憩回しが2つの班を回る時間割では、「重なり」が出ない" do
    groups = { "固定班" => %w[D E F], "固定班2" => %w[G H] }.map do |code, names|
      posts = names.map { |name| active_post(name, "multi_post", code:) }
      RotationGroup.create!(name: code, rotation_type: "multi_post", rotation_style: :stay, start_time: Time.zone.parse("08:00"),
                            end_time: Time.zone.parse("12:00"), slot_duration_minutes: 30)
      posts
    end
    keepers = groups.flatten.to_h { |post| [ post.id.to_s, [ staff("持ち場#{post.name}").id ] ] }
    reliever = staff("休憩回し1")

    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: keepers)
    visited = slots.select { |s| s.staff_id == reliever.id && s.duty? }.map(&:post_id).uniq
    assert (visited & groups[0].map(&:id)).any? && (visited & groups[1].map(&:id)).any?, "休憩回しの人は両方の班に入る"

    assert_no_real_double_booking
    assert_no_overlap_on_person_board
    # 休憩回しの人には札が付き、列は1つだけ
    assert_select ".person-staff", text: /休憩回し1/, count: 1
  end
end
