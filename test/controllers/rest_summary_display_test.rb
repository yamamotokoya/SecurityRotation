require "test_helper"

# 時間割の画面で、休憩の偏りと休憩の無い人を知らせる
class RestSummaryDisplayTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @date = Date.current
  end

  def group_with(name, type, staff_count, required: 1)
    post = Post.create!(name: "#{name}の持ち場", rotation_type: type, required_count: required)
    post.post_activations.create!(active_date: @date)
    group = RotationGroup.create!(name:, rotation_type: type, start_time: Time.zone.parse("08:00"),
                                  end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    group.post_ids = [ post.id ]
    group.set_staffs_on!(@date, staff_count.times.map { |i| Staff.create!(name: "#{name}#{i + 1}").id })
    RotationScheduleGenerator.new(group, date: @date).call
    group
  end

  test "1人で回す交代ありの配置の班には交代が無いと出て、見出しに休憩の分数が出る" do
    alone = group_with("一人班", "single_post", 1)
    pair = group_with("二人班", "single_post", 2)

    get board_rotation_groups_url(view: "place")
    assert_response :success

    assert_select "#rotation-board-#{alone.id} .rest-warning", text: /人が足りないため、休憩0分の人がいます.*一人班1/
    assert_select "#rotation-board-#{pair.id} .rest-warning", count: 0
    # 2人で4コマ(08:00〜10:00を30分ずつ)を交代するので、1人2コマ = 60分休める
    assert_select "#rotation-board-#{pair.id} .staff-rest-minutes", text: "休憩・待機 60分", count: 2
    assert_select ".rest-overview", text: /いちばん少ない人 0分（.*一人班1さん.*）.*いちばん多い人 60分/
  end

  test "交代なしの配置の班には休憩の時間を決めるよう促し、決めて作り直すと消える" do
    fixed = group_with("モニター室", "fixed", 1)

    get rotation_group_url(fixed)
    assert_select ".rest-warning", text: /交代なしの配置のため休憩が入っていません.*「休憩の時間」/

    fixed.posts.first.update!(break_start: "09:00", break_end: "09:30")
    RotationScheduleGenerator.new(fixed, date: @date).call

    get rotation_group_url(fixed)
    assert_select ".rest-warning", count: 0
    assert_select ".staff-rest-minutes", text: "休憩・待機 30分"
  end

  test "交代なしの配置の休憩の時間は、表で「空き」ではなく「（休憩の時間）」と出す。必要な時間の外の待機は休憩に数えない" do
    fixed = group_with("受付窓口", "fixed", 1)
    post = fixed.posts.first
    post.update!(need_start: "08:00", need_end: "09:30", break_start: "08:30", break_end: "09:00")
    RotationScheduleGenerator.new(fixed, date: @date).call

    get rotation_group_url(fixed)
    assert_select "#rotation-board-#{fixed.id} .place-gap", count: 0
    assert_select "#rotation-board-#{fixed.id} .post-board-closed", text: "（休憩の時間）", count: 1
    assert_select ".rest-warning", count: 0, text: /休憩が入っていません/

    get board_rotation_groups_url(post_id: post.id)
    assert_select ".post-board .place-gap", count: 0
    assert_select ".post-board .post-board-closed", text: "（休憩の時間）", count: 1
    assert_select ".post-board .post-board-closed", text: "（この時間は不要）", count: 1

    post.update!(break_start: "", break_end: "")
    RotationScheduleGenerator.new(fixed, date: @date).call
    get rotation_group_url(fixed)
    assert_select ".rest-warning", text: /交代なしの配置のため休憩が入っていません.*「休憩の時間」/, message: "待機(必要な時間の外)だけでは休憩に数えない"
  end

  test "休憩回しを班をまたいで共有する現場では、交代間隔がほかの班と違って共有できない班を案内する" do
    sites(:one).update!(shared_relief: true)
    group_with("三十分班", "single_post", 2)
    sixty = group_with("六十分班", "single_post", 2)
    sixty.update!(slot_duration_minutes: 60)
    RotationScheduleGenerator.new(sixty, date: @date).call

    get board_rotation_groups_url
    assert_select ".rest-unshared li", text: /六十分班（60分交代/
    assert_select ".rest-unshared li", text: /三十分班/
  end

  test "ローテーションの中だけで休憩を回す現場では、共有できない班の案内は出さない" do
    Site.update_all(shared_relief: false)
    group_with("三十分班", "single_post", 2)
    group_with("六十分班", "single_post", 2).update!(slot_duration_minutes: 60)

    get board_rotation_groups_url
    assert_select ".rest-unshared", count: 0
  end
end
