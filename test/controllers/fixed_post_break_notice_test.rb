require "test_helper"

# 2026-12-11 案C: 一日中の交代なしの配置(救護室など)の休憩は、計算は変えずに知らせるだけ。
# - 配置場所の登録・編集で、交代なし・必要な時間が空・休憩の時間が空なら「休憩0分になります」と出す(short-post が出し入れ)
# - 配置の画面・時間割の画面の案内を「配置場所の登録で休憩の時間を決める」にそろえる
# あわせて、人が足りなくて交代できない日の時間割の知らせは「人が足りないため、休憩0分の人がいます」と出す
class FixedPostBreakNoticeTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @date = Date.current
  end

  def break_note_hidden?
    css_select("[data-short-post-target=breakNote]").first.attributes.key?("hidden")
  end

  test "一日中の交代なしの配置で休憩の時間が空なら、編集画面に休憩0分になると出す" do
    post_record = Post.create!(name: "救護室", required_count: 1, rotation_type: "fixed")
    get edit_post_url(post_record)
    assert_select "[data-short-post-target=breakNote]", text: /休憩の時間を決めないと、この配置場所の人の休憩は0分になります/
    assert_not break_note_hidden?

    post_record.update!(break_start: "12:00", break_end: "13:00")
    get edit_post_url(post_record)
    assert break_note_hidden?, "休憩の時間を決めたら出さない"

    post_record.update!(break_start: nil, break_end: nil, need_start: "11:00", need_end: "14:00")
    get edit_post_url(post_record)
    assert break_note_hidden?, "必要な時間がある(一日中でない)なら出さない"

    post_record.update!(need_start: nil, need_end: nil, rotation_type: "single_post")
    get edit_post_url(post_record)
    assert break_note_hidden?, "交代ありの配置には出さない"
  end

  test "配置の画面では、一日中の交代なしの配置に、配置場所の登録で休憩の時間を決めるよう出し、編集画面へのリンクを添える" do
    PostActivation.delete_all
    sites(:one).update!(start_time: "10:00", end_time: "17:00", shared_relief: false)
    room = Post.create!(name: "救護室", required_count: 1, rotation_type: "fixed")
    room.post_activations.create!(active_date: @date)
    Staff.create!(name: "一郎").work_histories.create!(work_date: @date)
    post daily_plan_rotation_path, params: { policy: "standard" }

    get rotation_path
    assert_select "#post-card-#{room.id} .rest-forecast-fixed", text: /配置場所の登録で「休憩の時間」を決めてください（決めないと休憩0分）/ do
      assert_select "a[href^='#{edit_post_path(room)}']", text: "休憩の時間を決める"
    end
    assert_select ".caution-list li", text: /救護室.*配置場所の登録で「休憩の時間」を決めます/m
    assert_select "body", text: /時間割の画面で入れてください/, count: 0

    room.update!(break_start: "12:00", break_end: "13:00")
    get rotation_path
    assert_select "#post-card-#{room.id} .rest-forecast-fixed", text: /休憩は12:00〜13:00（配置場所の登録で決めた休憩の時間）/
  end

  test "人が足りずに交代できない日は「人が足りないため」、人がいるのに休憩0分の人がいるときは理由を言い切らない" do
    gate = Post.create!(name: "正門", rotation_type: "single_post", required_count: 1)
    gate.post_activations.create!(active_date: @date)
    group = RotationGroup.create!(name: "正門の回し", rotation_type: "single_post", start_time: Time.zone.parse("08:00"),
                                  end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    group.post_ids = [ gate.id ]
    staffs = %w[一郎 二郎 三郎].map { |name| Staff.create!(name:) }
    group.set_staffs_on!(@date, staffs.map(&:id))
    RotationScheduleGenerator.new(group, date: @date).call

    # 3人で1人分の配置を回す日に、手動で一郎の休憩を全部、配置に変えた(ほかの2人は休める)
    ichiro = staffs.first
    group.schedule_slots.where(work_date: @date, staff: ichiro).where.not(slot_type: :duty).update_all(slot_type: ScheduleSlot.slot_types[:duty], post_id: gate.id)

    get rotation_group_url(group)
    assert_select ".rest-warning", text: /休憩0分の人がいます（一郎）/
    assert_select ".rest-warning", text: /人が足りないため/, count: 0
    assert_select ".rest-warning", text: /交代がありません/, count: 0
  end
end
