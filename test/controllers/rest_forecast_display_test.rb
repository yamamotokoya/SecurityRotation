require "test_helper"

# 配置の画面に、班ごとの休憩の見込みと、偏りを縮める提案が出る
class RestForecastDisplayTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    # ここでは「ローテーションごと・配置場所ごとに付ける」(Site#shared_relief 切)の現場として確かめる(標準の「現場全体」は shared_relief_standard_test)
    Site.update_all(shared_relief: false)
    sites(:one).reload
  end

  test "見込みが各カードに出て、交代の無い班があれば提案が出る" do
    date = Date.current
    a, b = %w[単独A 単独B].map { |name| Post.create!(name:, rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: date) } }
    staffs = 4.times.map { |i| Staff.create!(name: "表示#{i + 1}").tap { |s| s.work_histories.create!(work_date: date) } }
    # 単独A 1人(交代なし)・単独B 3人
    WorkDay.create!(site: sites(:one), date:, assignments: { a.id.to_s => [ staffs[0].id ], b.id.to_s => staffs[1..3].map(&:id) })

    get rotation_url
    assert_response :success
    assert_select "[data-post-card='#{a.id}'] .rest-forecast-none", text: /交代なし/
    assert_select "[data-post-card='#{b.id}'] .rest-forecast", text: /休憩の見込み 約67%（3人・必要人数1人）/
    assert_select ".rest-suggestion", text: /「単独B」から「単独A」へ移すと/
  end

  def two_singles_with_standby(date)
    a, b = %w[単独A 単独B].map { |name| Post.create!(name:, rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: date) } }
    staffs = 4.times.map { |i| Staff.create!(name: "待機#{i + 1}").tap { |s| s.work_histories.create!(work_date: date) } }
    # 単独Aと単独Bに1人ずつ、待機が2人 → 1人ずつ休憩要員として入る
    WorkDay.create!(site: sites(:one), date:, assignments: { a.id.to_s => [ staffs[0].id ], b.id.to_s => [ staffs[1].id ] },
                    unassigned_staff_ids: staffs[2..3].map(&:id))
    [ a, b, staffs ]
  end

  def standby_id(post) = "standby:single_post:SINGLE_POST_#{post.id}"

  test "班の中で休憩を回すときは、待機の人がそれぞれの班のカードの待機メンバーに出て、待機の欄は出ない" do
    date = Date.current
    a, b, staffs = two_singles_with_standby(date)

    get rotation_url
    assert_select "[data-post-card='#{a.id}'] ul[data-drag-id='#{standby_id(a)}'] li", text: /待機3/
    assert_select "[data-post-card='#{b.id}'] ul[data-drag-id='#{standby_id(b)}'] li", text: /待機4/
    assert_select ".standby-pool", count: 0
    assert_select "#relief-mode button.is-current", text: "ローテーションごと"

    # 実際に時間割を作っても、カードに出た班へ入る
    RotationScheduleGenerator.call_grouped_by_code(date:, assignments: WorkDay.find_by!(date:).assignments)
    assert_equal [ a.name ], ScheduleSlot.where(work_date: date, staff: staffs[2]).map { |slot| slot.rotation_group.name }.uniq
    assert_equal [ b.name ], ScheduleSlot.where(work_date: date, staff: staffs[3]).map { |slot| slot.rotation_group.name }.uniq
  end

  test "待機メンバーを別の班へ移したり入れ替えたりでき、時間割もそのとおりに作られる" do
    date = Date.current
    a, b, staffs = two_singles_with_standby(date)

    # 待機3を単独Bの待機メンバーへ移す → 単独Bに2人の休憩要員
    patch rotation_url, params: { staff_id: staffs[2].id, from_id: standby_id(a), to_id: standby_id(b) }, as: :json
    assert_response :success
    work_day = WorkDay.find_by!(date:)
    # 動かしていない待機4は、元の単独Bのまま(1人動かしても、ほかの人は勝手に動かない)
    assert_equal [ staffs[2].id, staffs[3].id ].sort, work_day.standby_groups["single_post:SINGLE_POST_#{b.id}"].sort
    assert_nil work_day.standby_groups["single_post:SINGLE_POST_#{a.id}"]
    assert_includes work_day.unassigned_staff_ids, staffs[2].id

    get rotation_url
    assert_select "ul[data-drag-id='#{standby_id(b)}'] li", count: 2
    assert_select "[data-post-card='#{a.id}'] .rest-forecast-none", text: /交代なし/

    # 待機4(単独B)と、単独Aの配置メンバー(待機1)を入れ替える
    patch rotation_url, params: { staff_id: staffs[3].id, from_id: standby_id(b), to_id: a.id.to_s, target_slot_id: staffs[0].id }, as: :json
    work_day.reload
    assert_equal [ staffs[3].id ], work_day.assignments[a.id.to_s]
    assert_includes work_day.standby_groups["single_post:SINGLE_POST_#{b.id}"], staffs[0].id

    RotationScheduleGenerator.call_grouped_by_code(date:, assignments: work_day.assignments, standby: work_day.standby_groups)
    in_group = ->(staff) { ScheduleSlot.where(work_date: date, staff:).map { |slot| slot.rotation_group.name }.uniq }
    assert_equal [ b.name ], in_group.(staffs[0])
    assert_equal [ b.name ], in_group.(staffs[2])
    assert_equal [ a.name ], in_group.(staffs[3])
  end

  test "自動配置をやり直すと、待機メンバーを手で決めた分は白紙に戻る" do
    date = Date.current
    a, b, staffs = two_singles_with_standby(date)
    WorkDay.find_by!(date:).update!(standby_groups: { "single_post:SINGLE_POST_#{b.id}" => [ staffs[2].id ] })

    post daily_plan_rotation_url, params: { policy: "standard" }
    assert_equal({}, WorkDay.find_by!(date:).standby_groups)
  end

  test "すべての配置場所に入る現場では、待機の人が休憩回しとして、まとまりの休憩に入ると分かる" do
    sites(:one).update!(shared_relief: true)
    date = Date.current
    a, b = %w[単独A 単独B].map { |name| Post.create!(name:, rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: date) } }
    staffs = 3.times.map { |i| Staff.create!(name: "回し#{i + 1}").tap { |s| s.work_histories.create!(work_date: date) } }
    WorkDay.create!(site: sites(:one), date:, assignments: { a.id.to_s => [ staffs[0].id ], b.id.to_s => [ staffs[1].id ] },
                    unassigned_staff_ids: [ staffs[2].id ])

    get rotation_url
    assert_select ".standby-pool-help", text: /休憩回し.*名札に出ている所の休憩に入ります/
    assert_select ".standby-pool-help", text: /上の［ローテーションごと］を押します/
    assert_select ".standby-pool-list li", text: /回し3.*休憩回し/
    assert_select ".standby-destination", text: "休憩回し（「単独A」「単独B」の休憩に入る）"
  end

  # 作り手の声 2026-12-19: 配置したあとで出勤にした人が、「全体で回す」の日だけ休憩回しの一覧に出なかった
  test "全体で回す日に、配置したあとで出勤にした人も休憩回しの一覧に出る" do
    sites(:one).update!(shared_relief: true)
    date = Date.current
    a, b = %w[単独A 単独B].map { |name| Post.create!(name:, rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: date) } }
    staffs = 3.times.map { |i| Staff.create!(name: "回し#{i + 1}").tap { |s| s.work_histories.create!(work_date: date) } }
    WorkDay.create!(site: sites(:one), date:, assignments: { a.id.to_s => [ staffs[0].id ], b.id.to_s => [ staffs[1].id ] },
                    unassigned_staff_ids: [ staffs[2].id ])
    late = 2.times.map { |i| Staff.create!(name: "あとから#{i + 1}").tap { |s| s.work_histories.create!(work_date: date) } }

    get rotation_url
    assert_select ".standby-pool-count", text: "3人"
    late.each { |staff| assert_select ".standby-pool-list li", text: /#{staff.name}.*休憩回し/ }
    assert_select ".standby-pool-list li", text: /回し3/
  end

  test "班をまたいで回す現場で、休憩回しに D の人がいて、重要な配置場所があれば知らせる" do
    sites(:one).update!(shared_relief: true)
    date = Date.current
    a, b = %w[単独A 単独B].map { |name| Post.create!(name:, rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: date) } }
    a.update!(important: true)
    staffs = 3.times.map { |i| Staff.create!(name: "回し#{i + 1}").tap { |s| s.work_histories.create!(work_date: date) } }
    staffs[2].update!(grade_override: "D")
    WorkDay.create!(site: sites(:one), date:, assignments: { a.id.to_s => [ staffs[0].id ], b.id.to_s => [ staffs[1].id ] },
                    unassigned_staff_ids: [ staffs[2].id ])

    get rotation_url
    assert_select ".caution-list", text: /休憩回しを共有するまとまりには重要な配置場所「単独A」があり、要注意（D）の回し3さんが休憩回しで入ります。/
  end

  test "重要な配置場所を含む班に D の人がいれば、班の名前と重要な配置場所を出して知らせる" do
    date = Date.current
    gate = Post.create!(name: "正面ゲート", rotation_type: "multi_post", rotation_group_code: "西園", important: true)
    lot = Post.create!(name: "駐車場", rotation_type: "multi_post", rotation_group_code: "西園")
    [ gate, lot ].each { |p| p.post_activations.create!(active_date: date) }
    holder = Staff.create!(name: "ゲート担当")
    careful = Staff.create!(name: "大川", grade_override: "D")
    [ holder, careful ].each { |s| s.work_histories.create!(work_date: date) }
    # 手で駐車場へ入れた形
    WorkDay.create!(site: sites(:one), date:, assignments: { gate.id.to_s => [ holder.id ], lot.id.to_s => [ careful.id ] })

    get rotation_url
    assert_select ".caution-list", text: /「西園」のローテーションには重要な配置場所「正面ゲート」があり、要注意（D）の大川さんが交代で入ります。/
    assert_select "[data-post-card='#{lot.id}'] .pill-warn", text: "要注意の人がいる"
  end
end
