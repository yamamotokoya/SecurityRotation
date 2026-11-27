require "test_helper"

# 配置の画面の「休憩の偏りを縮める提案」に、名札のドラッグで従ったときに、本当にその数字になるか。
# ドラッグは drag_controller.js と同じ決まりで送る:
#   - 落とした欄に名札があり、その欄が「名札に重ねたときだけ入れ替える」(data-drag-swap="hover")で
#     なければ、その欄の最後の名札と入れ替える
#   - data-drag-swap="hover" の欄では、空いたところへ落とせば、入れ替えずに移すだけ
class RestSuggestionDragTest < ActionDispatch::IntegrationTest
  setup do
    # ここでは「ローテーションごと・配置場所ごとに付ける」(Site#shared_relief 切)の現場として確かめる(標準の「現場全体」は shared_relief_standard_test)
    Site.update_all(shared_relief: false)
    sites(:one).reload
    sign_in_as users(:one)
    @date = Date.current
  end

  def rotate_group(code, names)
    posts = names.map do |name|
      Post.create!(name:, rotation_type: "multi_post", rotation_group_code: code, required_count: 1)
        .tap { |post| post.post_activations.create!(active_date: @date) }
    end
    RotationGroup.create!(name: code, rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
    posts
  end

  def single(name) = Post.create!(name:, rotation_type: "single_post", required_count: 1).tap { |p| p.post_activations.create!(active_date: @date) }

  def staff(name) = Staff.create!(name:).tap { |s| s.work_histories.create!(work_date: @date) }

  def page = Nokogiri::HTML(response.body)

  def suggestion_node = page.at_css(".rest-suggestion")

  # 提案の文から「休憩の差が 67%↔43% から 50%↔50%」の2組の数字を取り出す
  def suggestion_numbers
    text = suggestion_node&.text.to_s.gsub(/\s+/, "")
    m = text.match(/休憩の差が(\d+)%↔(\d+)%から(\d+)%↔(\d+)%/)
    m && [ [ m[1].to_i, m[2].to_i ], [ m[3].to_i, m[4].to_i ] ]
  end

  # 画面に出ている休憩の見込みの割合(交代のある班・配置場所だけ)の最大と最小
  def shown_extremes
    rates = page.css(".rest-forecast").filter_map { |el| el.text[/約(\d+)%/, 1]&.to_i }
    [ rates.max, rates.min ]
  end

  # 名札が今入っている欄(data-drag-id)
  def list_of(staff_id) = page.at_css("li[data-staff-id='#{staff_id}']").ancestors("ul[data-drag-id]").first["data-drag-id"]

  # drag_controller.js と同じ決まりで、名札を to の欄の空いたところへ落とす
  def drag!(staff_id, to)
    from = list_of(staff_id)
    target_list = page.at_css("ul[data-drag-id='#{to}']")
    assert target_list, "落とす先の欄「#{to}」が画面にある"
    target = nil
    if target_list["data-drag-swap"] != "hover"
      target = target_list.css("li[data-slot-id]").map { |li| li["data-slot-id"] }.reject { |id| id == staff_id.to_s }.last
    end
    patch rotation_path, params: { slot_id: staff_id, staff_id:, target_slot_id: target, from_id: from, to_id: to }, as: :json
    assert_response :success
  end

  # 提案に書かれた落とす先(data-drop-to)へ、提案の人を落とす
  def follow_suggestion!
    node = suggestion_node
    staff_id = node["data-staff-id"]
    drop_to = node["data-drop-to"]
    assert staff_id.present? && drop_to.present?, "提案に、移す人と落とす先が書いてある"
    drag!(staff_id, drop_to)
  end

  test "①(複数の配置場所を回る)の班と単独: 提案は移す先の班の待機の欄へ落とすように書き、従うとその数字になる" do
    cycle = rotate_group("循環", %w[循環1 循環2 循環3])
    a = single("単独A")
    b = single("単独B")
    s = 8.times.map { |i| staff("見込み#{i + 1}") }
    # 単独A 1人(交代なし)・単独B 3人(67%)・循環 4人(25%)
    WorkDay.create!(site: sites(:one), date: @date,
                    assignments: { a.id.to_s => [ s[0].id ], b.id.to_s => s[1..3].map(&:id), cycle[0].id.to_s => s[4..5].map(&:id),
                                   cycle[1].id.to_s => [ s[6].id ], cycle[2].id.to_s => [ s[7].id ] },
                    unassigned_staff_ids: [])

    get rotation_url
    before, after = suggestion_numbers
    assert_equal [ 67, 0 ], before
    assert_match(/\Astandby:/, suggestion_node["data-drop-to"], "単独Aのカードの待機の欄へ落とす")
    assert_match "「単独A」の休憩回しの欄", suggestion_node.text

    follow_suggestion!
    get rotation_url
    assert_equal after, shown_extremes
    if (again = suggestion_numbers)
      assert_operator again.first.first - again.first.last, :<, before.first - before.last, "次の提案が出るなら、差は実際に縮んでいる"
    end
  end

  # ---- 自動配置の時点で、提案の配置にしておく ----

  def staff_graded(name, grade) = Staff.create!(name:, grade_override: grade).tap { |s| s.work_histories.create!(work_date: @date) }

  def auto_allocate!
    post daily_plan_rotation_url, params: { policy: "standard" }
    assert_redirected_to board_rotation_groups_path
    flash[:notice]
  end

  test "①の班と単独(重要な配置場所あり): 自動配置の直後は提案が出ない" do
    rotate_group("循環", %w[循環1 循環2 循環3])
    single("単独A").update!(important: true)
    single("単独B")
    6.times { |i| staff("出勤#{i + 1}") }
    3.times { |i| staff_graded("要注意#{i + 1}", "D") }

    auto_allocate!
    get rotation_url
    assert_nil suggestion_node
  end

  test "班をまたぐ休憩回し(Site#shared_relief オン)でも、自動配置の直後は提案が出ない" do
    sites(:one).update!(shared_relief: true)
    rotate_group("循環", %w[循環1 循環2])
    single("単独A").update!(important: true)
    monitor = Post.create!(name: "監視", rotation_type: "multi_post", rotation_group_code: "監視班", required_count: 1)
    monitor.post_activations.create!(active_date: @date)
    RotationGroup.create!(name: "監視班", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("17:00"), slot_duration_minutes: 60)
    5.times { |i| staff("出勤#{i + 1}") }
    3.times { |i| staff_graded("要注意#{i + 1}", "D") }

    auto_allocate!
    get rotation_url
    assert_nil suggestion_node
  end
end
