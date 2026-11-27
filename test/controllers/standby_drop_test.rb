require "test_helper"

# 配置の画面で、名札を班の待機の欄へ落としたときに送るもの(drag_controller.js)と、保存されるもの。
#   - 待機の欄の上の帯・名札の間の空いたところで離す → 入れ替えずに加わる(target_slot_id なし)。もとから待機の人は残る。
#     ただし、配置場所が必要人数より少なくなるときは移さない(入れ替えだけ)
#   - 待機の名札の真ん中で離す → その人と入れ替わる
#   - 待機の名札を配置場所の名札へ → 入れ替わる
# 画面の部品: 待機の欄は data-drag-swap="hover"(名札をこの欄へは入れず、指の位置で決める)
class StandbyDropTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @date = Date.current
    @gate, @desk = %w[正面ゲート 受付].map do |name|
      Post.create!(name:, rotation_type: "multi_post", rotation_group_code: "正面", required_count: 1)
          .tap { |post| post.post_activations.create!(active_date: @date) }
    end
    RotationGroup.create!(name: "正面", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
    %w[伊藤 鈴木 高橋].each { |name| Staff.create!(name:).tap { |s| s.work_histories.create!(work_date: @date) } }
    post daily_plan_rotation_url, params: { policy: "standard" }
    get rotation_url
  end

  def page = Nokogiri::HTML(response.body)
  def standby_list = page.at_css("ul[data-drag-id^='standby:']")
  def names_in(list) = list.css("li[data-staff-id] strong").map { |el| el.text.strip }
  def post_list(post) = page.at_css("ul[data-drag-id='#{post.id}']")

  def drop!(staff_id, from:, to:, target: nil)
    patch rotation_path, params: { slot_id: staff_id, staff_id:, target_slot_id: target, from_id: from, to_id: to, cascade: true }, as: :json
    assert_response :success
    get rotation_url
  end

  test "待機の欄は、名札の真ん中に重ねたときだけ入れ替える欄(data-drag-swap=hover)" do
    assert_equal "hover", standby_list["data-drag-swap"]
    assert_equal 1, names_in(standby_list).size, "前提: 待機は1人"
  end

  test "配置場所の名札を待機の帯へ落としても、必要人数を割るときは移さない" do
    waiting = names_in(standby_list)
    mover = post_list(@gate).at_css("li[data-staff-id]")
    patch rotation_path, params: { slot_id: mover["data-staff-id"], staff_id: mover["data-staff-id"], from_id: @gate.id.to_s,
                                   to_id: standby_list["data-drag-id"], cascade: true }, as: :json
    assert_response :unprocessable_entity
    get rotation_url
    assert_equal waiting, names_in(standby_list)
    assert_equal [ mover.at_css("strong").text.strip ], post_list(@gate).css("li[data-staff-id] strong").map { |el| el.text.strip }
    assert_equal "1", post_list(@gate)["data-drag-capacity"], "画面にも必要人数を渡す(帯に「加われません」を出す)"
  end

  test "必要人数より多く入っている配置場所の名札を待機の帯へ落とすと、加わるだけで、もとから待機の人は消えない" do
    helper = Staff.create!(name: "応援").tap { |s| s.work_histories.create!(work_date: @date) }
    work_day = WorkDay.find_by!(date: @date)
    work_day.update!(assignments: work_day.assignments.merge(@gate.id.to_s => work_day.assignments[@gate.id.to_s] + [ helper.id ]))
    get rotation_url
    waiting = names_in(standby_list)
    mover = post_list(@gate).at_css("li[data-staff-id]")
    drop!(mover["data-staff-id"], from: @gate.id.to_s, to: standby_list["data-drag-id"])

    assert_equal (waiting + [ mover.at_css("strong").text.strip ]).sort, names_in(standby_list).sort
    assert_equal [ "応援" ], post_list(@gate).css("li[data-staff-id] strong").map { |el| el.text.strip }, "動かした人は正面ゲートから外れる"
  end

  test "待機の名札の真ん中で離すと入れ替わり、待機の名札を配置場所の名札へ落としても入れ替わる" do
    waiting = standby_list.at_css("li[data-staff-id]")
    mover = post_list(@desk).at_css("li[data-staff-id]")
    drop!(mover["data-staff-id"], from: @desk.id.to_s, to: standby_list["data-drag-id"], target: waiting["data-slot-id"])
    assert_equal [ mover.at_css("strong").text.strip ], names_in(standby_list)
    assert_equal waiting.at_css("strong").text.strip, post_list(@desk).at_css("li strong").text.strip

    back = standby_list.at_css("li[data-staff-id]")
    target = post_list(@desk).at_css("li[data-staff-id]")
    drop!(back["data-staff-id"], from: standby_list["data-drag-id"], to: @desk.id.to_s, target: target["data-slot-id"])
    assert_equal [ waiting.at_css("strong").text.strip ], names_in(standby_list)
  end
end
