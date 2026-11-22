require "test_helper"

# 自動配置画面の「休憩の偏りを縮める提案」に、名札のドラッグで従ったときに、本当にその数字になるか。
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

  def stay_group(code, names, important: [])
    posts = names.map do |name|
      Post.create!(name:, rotation_type: "multi_post", rotation_group_code: code, required_count: 1, important: important.include?(name))
        .tap { |post| post.post_activations.create!(active_date: @date) }
    end
    RotationGroup.create!(name: code, rotation_type: "multi_post", rotation_style: :stay, start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
    posts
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

  test "本番の形: ②の班2つ(4席・7人)と、67%の東棟館内巡回。提案どおりに移すと、提案の数字になり、同じ提案はもう出ない" do
    front = stay_group("正面", %w[正面玄関 受付], important: %w[受付])
    east = stay_group("東棟", %w[東棟正面ゲート 東棟受付], important: %w[東棟正面ゲート 東棟受付])
    patrol = single("東棟館内巡回")
    keepers = (front + east).to_h { |post| [ post, staff("持ち場#{post.name}") ] }
    relievers = 3.times.map { |i| staff("休憩回し#{i + 1}") }
    patrollers = [ staff("吉川尚輝"), staff("巡回2"), staff("巡回3") ]
    WorkDay.create!(site: sites(:one), date: @date,
                    assignments: keepers.to_h { |post, s| [ post.id.to_s, [ s.id ] ] }.merge(patrol.id.to_s => patrollers.map(&:id)),
                    unassigned_staff_ids: relievers.map(&:id))

    get rotation_url
    assert_response :success
    assert_select ".cluster-card .rest-forecast", text: /約43%（休憩回しを共有・全体で7人・必要人数4人）/
    assert_select "[data-post-card='#{patrol.id}'] .rest-forecast", text: /約67%/
    before, after = suggestion_numbers
    assert_equal [ 67, 43 ], before
    assert_equal [ 50, 50 ], after

    follow_suggestion!
    get rotation_url
    assert_equal after, shown_extremes, "移したあとの見込みが、提案の数字と同じ"
    assert_select ".cluster-card .rest-forecast", text: /約50%（休憩回しを共有・全体で8人・必要人数4人）/
    assert_nil suggestion_node, "差は縮んだので、同じ偏りの提案はもう出ない"
  end

  test "②の班の配置場所の名札に重ねて落とすと入れ替わるだけなので、提案は「待機（休憩を回す人）」の欄へ落とすように書く" do
    front = stay_group("正面", %w[正面玄関 受付])
    patrol = single("巡回")
    keepers = front.to_h { |post| [ post, staff("持ち場#{post.name}") ] }
    patrollers = 3.times.map { |i| staff("巡回#{i + 1}") }
    WorkDay.create!(site: sites(:one), date: @date,
                    assignments: keepers.to_h { |post, s| [ post.id.to_s, [ s.id ] ] }.merge(patrol.id.to_s => patrollers.map(&:id)),
                    unassigned_staff_ids: [])

    get rotation_url
    # ②の休憩回しがまだ0人でも、落とす先の「待機（休憩を回す人）」の欄は出す
    assert_select "ul[data-drag-id='unassigned'][data-drag-swap='hover']"
    assert_equal "unassigned", suggestion_node["data-drop-to"]
    assert_match "「待機（休憩を回す人）」の欄", suggestion_node.text

    _, after = suggestion_numbers
    follow_suggestion!
    get rotation_url
    assert_equal after, shown_extremes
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
    assert_match "「単独A」の待機の欄", suggestion_node.text

    follow_suggestion!
    get rotation_url
    assert_equal after, shown_extremes
    if (again = suggestion_numbers)
      assert_operator again.first.first - again.first.last, :<, before.first - before.last, "次の提案が出るなら、差は実際に縮んでいる"
    end
  end

  test "再現: ②の班の配置場所のカードへ落とすと、そこの人と入れ替わるだけで人数は変わらず、名前だけ違う同じ偏りが残る" do
    front = stay_group("正面", %w[正面玄関 受付], important: %w[受付])
    east = stay_group("東棟", %w[東棟正面ゲート 東棟受付], important: %w[東棟正面ゲート 東棟受付])
    patrol = single("東棟館内巡回")
    keepers = (front + east).to_h { |post| [ post, staff("持ち場#{post.name}") ] }
    relievers = 3.times.map { |i| staff("休憩回し#{i + 1}") }
    patrollers = [ staff("吉川尚輝"), staff("巡回2"), staff("巡回3") ]
    WorkDay.create!(site: sites(:one), date: @date,
                    assignments: keepers.to_h { |post, s| [ post.id.to_s, [ s.id ] ] }.merge(patrol.id.to_s => patrollers.map(&:id)),
                    unassigned_staff_ids: relievers.map(&:id))

    get rotation_url
    drag!(patrollers.first.id, front.first.id.to_s)
    get rotation_url
    assert_equal [ 67, 43 ], shown_extremes, "入れ替わりなので、見込みは変わらない"
    assert_includes list_of(keepers[front.first].id), patrol.id.to_s, "正面玄関にいた人が東棟館内巡回へ押し出される"
  end

  # ---- 自動配置の時点で、提案の配置にしておく ----

  def staff_graded(name, grade) = Staff.create!(name:, grade_override: grade).tap { |s| s.work_histories.create!(work_date: @date) }

  def auto_allocate!
    post rotation_url, params: { policy: "standard" }
    assert_redirected_to rotation_path
    flash[:notice]
  end

  def production_shape
    front = stay_group("正面", %w[正面玄関 受付], important: %w[受付])
    east = stay_group("東棟", %w[東棟正面ゲート 東棟受付], important: %w[東棟正面ゲート 東棟受付])
    patrol = single("東棟館内巡回")
    people = 8.times.map { |i| staff("出勤#{i + 1}") }
    careful = [ staff_graded("要注意1", "D"), staff_graded("要注意2", "D") ]
    [ front + east, patrol, people, careful ]
  end

  test "本番の形で自動配置すると、D の人が重要な②のまとまりを避けて偏る分を当てはめておき、直後の画面に提案は出ない" do
    stay_posts, patrol, _, careful = production_shape

    notice = auto_allocate!
    assert_match(/休憩の偏りを縮めるため、.+さんを「正面・東棟」の休憩回しへ.*回しました。/, notice)
    get rotation_url
    assert_nil suggestion_node, "自動配置の直後は提案が出ない"
    assert_equal [ 50, 50 ], shown_extremes
    assert_select "[data-post-card='#{patrol.id}'] .assign-reason", text: "休憩の偏りを縮めるため、待機から入れました"

    # 決まり: D の人は重要な配置場所にも、重要な配置場所のある②のまとまりの休憩回しにも入らない
    work_day = WorkDay.find_by!(date: @date)
    forecast = RestForecast.new(Post.for_rotation.active_on(@date), Staff.attending_on(@date), work_day.assignments,
                                standby: work_day.standby_groups, date: @date, unassigned: work_day.unassigned_staff_ids)
    careful.each do |d|
      assert_not stay_posts.any? { |post| work_day.assignments[post.id.to_s]&.include?(d.id) && post.important? }
      assert_not forecast.destination_for(d)&.stay, "#{d.name}さんは②の休憩回しにならない"
    end
    assert_empty forecast.stay_caution_texts
  end

  test "自動配置のあと、ドラッグで偏らせると提案が出て、従うと消える" do
    production_shape
    auto_allocate!
    get rotation_url
    assert_nil suggestion_node

    # ②の休憩回しの人を、東棟館内巡回の待機の欄へ2人入れて偏らせる
    patrol_list = page.at_css("[data-post-card] ul[data-drag-id^='standby:']")["data-drag-id"]
    2.times do
      reliever = page.css("ul[data-drag-id='unassigned'] li[data-staff-id]").first["data-staff-id"]
      drag!(reliever, patrol_list)
      get rotation_url
    end
    assert suggestion_node, "手動で偏らせたので提案が出る"
    _, after = suggestion_numbers
    follow_suggestion!
    get rotation_url
    assert_equal after, shown_extremes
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
