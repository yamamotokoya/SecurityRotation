require "test_helper"

class RotationsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  # ★ 修正: scaffold が生成したまま(rotations_show_url / rotations_create_url
  # という存在しないヘルパーを使っていた)だったため、実際のルート
  # (root と単数リソース rotation の show / create)に合わせて書き直す。
  test "root shows the rotation screen" do
    get root_url
    assert_response :success
  end

  test "should get show" do
    get rotation_url
    assert_response :success
  end

  test "［配置から時間割まで作る］で配置して時間割まで作り、時間割の画面へ。配置だけの［自動で配置する］の道は無い" do
    Post.create!(name: "正門", required_count: 1, rotation_type: "single_post").post_activations.create!(active_date: Date.current)
    Staff.create!(name: "出勤太郎").work_histories.create!(work_date: Date.current)
    post daily_plan_rotation_url, params: { policy: "standard" }
    assert_redirected_to board_rotation_groups_path
    assert_no_match(/時間割を作成しました/, flash[:notice].to_s, "作れたことは時間割の画面で分かるので、一番上の知らせは出さない")
    assert ScheduleSlot.where(work_date: Date.current).exists?

    assert_raises(ActionController::RoutingError) do
      Rails.application.routes.recognize_path("/rotation", method: :post)
    end
  end

  test "a post switched from multi_post to single_post shows up as standalone, not still under its old circulating group" do
    staff = Staff.create!(name: "検証太郎", employee_number: "disp-1")
    staff.work_histories.create!(work_date: Date.current)

    post = Post.create!(name: "東園巡回", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園エリア")

    # ポスト編集画面と同じ経路(PostsController#update)で交代ありの配置へ変更する
    patch post_url(post), params: { post: { name: post.name, required_count: post.required_count, rotation_type: "single_post", rotation_group_code: "" } }
    assert post.reload.rotation_group_code.nil?
    post.post_activations.create!(active_date: Date.current)

    post daily_plan_rotation_path, params: { policy: "standard" }
    get rotation_path
    assert_response :success

    assert_select ".cluster-title", text: "東園エリア", count: 0
    assert_select "[data-post-card='#{post.id}'] .pill", text: "交代あり"
  end

  test "自動配置の理由を保存し、手動で動かした人は「手動で変更」になる" do
    target = Post.create!(name: "理由検証ポスト", required_count: 1, rotation_type: "single_post")
    target.post_activations.create!(active_date: Date.current)
    staff = Staff.create!(name: "理由検証さん", staff_type: "アルバイト")
    staff.work_histories.create!(work_date: Date.current)

    post daily_plan_rotation_path, params: { policy: "standard" }
    work_day = WorkDay.find_by!(date: Date.current)
    holder = work_day.assignments[target.id.to_s].first
    assert work_day.assignment_notes.dig(target.id.to_s, "reasons", holder.to_s).present?

    # 休憩回しの人と入れ替えて、また入れ替えて戻す(1人だけ休憩回しへ移すと必要人数を割るので、入れ替えで動かす)
    other = Staff.create!(name: "理由検証二郎", staff_type: "アルバイト")
    other.work_histories.create!(work_date: Date.current)
    work_day.update!(unassigned_staff_ids: work_day.unassigned_staff_ids + [ other.id ])
    patch rotation_path, params: { staff_id: holder, target_slot_id: other.id, from_id: target.id.to_s, to_id: "unassigned" }, as: :json
    patch rotation_path, params: { staff_id: holder, target_slot_id: other.id, from_id: "unassigned", to_id: target.id.to_s }, as: :json
    assert_equal [ "手動で変更" ], work_day.reload.assignment_notes.dig(target.id.to_s, "reasons", holder.to_s)

    get rotation_path
    assert_response :success
    assert_match "手動で変更", response.body
  end

  test "配置場所から休憩回しへ1人で移すと必要人数を割るときは移さず、入れ替えならできる" do
    gate = Post.create!(name: "南口", required_count: 2, rotation_type: "single_post")
    a, b, c = %w[秋山 馬場 千葉].map { |n| Staff.create!(name: n, staff_type: "アルバイト").tap { |s| s.work_histories.create!(work_date: Date.current) } }
    work_day = WorkDay.find_or_create_by!(date: Date.current)
    work_day.update!(assignments: { gate.id.to_s => [ a.id, b.id ] }, unassigned_staff_ids: [ c.id ])

    patch rotation_path, params: { staff_id: b.id, from_id: gate.id.to_s, to_id: "unassigned" }, as: :json
    assert_response :unprocessable_entity
    assert_match "「南口」は必要人数が2人なので、休憩回しには移せません", response.parsed_body["message"]
    assert_equal [ a.id, b.id ], work_day.reload.assignments[gate.id.to_s]

    patch rotation_path, params: { staff_id: b.id, from_id: gate.id.to_s, to_id: "standby:#{gate.id}" }, as: :json
    assert_response :unprocessable_entity

    patch rotation_path, params: { staff_id: b.id, target_slot_id: c.id, from_id: gate.id.to_s, to_id: "unassigned" }, as: :json
    assert_response :success
    assert_equal [ a.id, c.id ], work_day.reload.assignments[gate.id.to_s]
    assert_includes work_day.unassigned_staff_ids.map(&:to_i), b.id

    # 必要人数より多く入っている配置場所からは、1人で休憩回しへ移せる
    work_day.update!(assignments: { gate.id.to_s => [ a.id, b.id, c.id ] }, unassigned_staff_ids: [])
    patch rotation_path, params: { staff_id: c.id, from_id: gate.id.to_s, to_id: "unassigned" }, as: :json
    assert_response :success
    assert_equal [ a.id, b.id ], work_day.reload.assignments[gate.id.to_s]
  end

  test "時間割を作ったあとに名札を動かすと、配置と時間割の画面で時間割が前の配置のままだと知らせ、作り直すと消える" do
    PostActivation.delete_all
    gate = Post.create!(name: "東口", required_count: 1, rotation_type: "single_post")
    gate.post_activations.create!(active_date: Date.current)
    a, b = %w[青木 石田].map { |n| Staff.create!(name: n, staff_type: "アルバイト").tap { |s| s.work_histories.create!(work_date: Date.current) } }
    post daily_plan_rotation_path, params: { policy: "standard" }
    work_day = WorkDay.find_by!(date: Date.current)
    assert_not work_day.schedule_outdated
    get rotation_path
    assert_select ".schedule-outdated-note", count: 0

    holder = work_day.assignments[gate.id.to_s].first
    other = ([ a.id, b.id ] - [ holder ]).first
    patch rotation_path, params: { staff_id: holder, target_slot_id: other, from_id: gate.id.to_s, to_id: "unassigned" }, as: :json
    assert work_day.reload.schedule_outdated

    get rotation_path
    assert_select ".schedule-outdated-note", text: /時間割（スタッフの共有リンクも）は、まだ前の配置のままです/
    assert_select ".schedule-outdated-note a[href='#make-schedule']"
    assert_select "#make-schedule .btn-submit-schedule", text: "この配置で時間割を再作成する"
    get board_rotation_groups_path
    assert_select ".schedule-outdated-note a[href=?]", rotation_path(anchor: "make-schedule"), text: "配置に戻って作り直す"

    post generate_by_code_rotation_groups_path
    assert_not work_day.reload.schedule_outdated
    get board_rotation_groups_path
    assert_select ".schedule-outdated-note", count: 0
  end

  test "時間割を作る前に名札を動かしても、時間割が古いとは知らせない" do
    gate = Post.create!(name: "西口", required_count: 1, rotation_type: "single_post")
    a, b = %w[上田 江藤].map { |n| Staff.create!(name: n, staff_type: "アルバイト").tap { |s| s.work_histories.create!(work_date: Date.current) } }
    ScheduleSlot.where(work_date: Date.current).delete_all
    work_day = WorkDay.find_or_create_by!(date: Date.current)
    work_day.update!(assignments: { gate.id.to_s => [ a.id ] }, unassigned_staff_ids: [ b.id ])
    patch rotation_path, params: { staff_id: a.id, target_slot_id: b.id, from_id: gate.id.to_s, to_id: "unassigned" }, as: :json
    assert_response :success
    assert_not work_day.reload.schedule_outdated
  end

  test "配置のカードに、点数の代わりに評価の札と配置場所の条件を出す" do
    PostActivation.delete_all # ほかの配置場所はこの日は使わない
    gate = Post.create!(name: "正面ゲート", required_count: 2, rotation_type: "single_post", important: true, min_a_count: 1)
    gate.post_activations.create!(active_date: Date.current)
    skilled = Staff.create!(name: "鈴木", staff_type: "アルバイト")
    90.times { |n| skilled.work_histories.create!(work_date: Date.current - 1 - n) }
    careful = Staff.create!(name: "要注意さん", staff_type: "社員", grade_override: "D")
    rookie = Staff.create!(name: "新人さん", staff_type: "社員")
    [ skilled, careful, rookie ].each { |s| s.work_histories.create!(work_date: Date.current) }

    post daily_plan_rotation_path, params: { policy: "standard" }
    work_day = WorkDay.find_by!(date: Date.current)
    assert_equal [ skilled.id, rookie.id ], work_day.assignments[gate.id.to_s]
    assert_includes work_day.unassigned_staff_ids.map(&:to_i), careful.id

    get rotation_path
    card = "[data-post-card='#{gate.id}']"
    assert_select "#{card} .pill", text: "重要"
    assert_select "#{card} .post-card-members .grade-badge-a", 1
    assert_select "#{card} .post-card-members .grade-badge-c", 1
    assert_select "#{card} .post-card-members .grade-badge[title*='A 一人前']", 1
    assert_select "#{card} .post-card-meta", text: "必要 2人（今 2人）・A以上 1人（今 1人）"
    assert_select "#{card} .assign-reason", text: /A以上が1人要る配置場所なので、A の鈴木さんを選択/
    assert_select ".slot-item .grade-badge-d", 1
    assert_select ".grade-legend", 1
    assert_no_match(/\d+点/, css_select(".rotation-main").text)
  end

  test "重要な配置場所に D の人を手で入れたら、気をつけることに出す" do
    Post.destroy_all
    gate = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post", important: true)
    gate.post_activations.create!(active_date: Date.current)
    careful = Staff.create!(name: "大川", grade_override: "D")
    careful.work_histories.create!(work_date: Date.current)

    post daily_plan_rotation_path, params: { policy: "standard" }
    patch rotation_path, params: { staff_id: careful.id, from_id: "unassigned", to_id: gate.id.to_s }, as: :json

    get rotation_path
    assert_select ".caution-list", text: /「正面ゲート」は重要な配置場所ですが、要注意（D）の大川さんが入ります。/
    assert_select "[data-post-card='#{gate.id}'] .pill-warn", text: "要注意の人がいる"
  end

  test "以前の方針の名前で保存した日も、方針の選択肢は新しい名前で選ばれる" do
    WorkDay.find_or_create_by!(date: Date.current).update!(policy: "reserve_rookie", assignments: {})
    get rotation_path
    assert_select "#policy_select option[selected]", text: "標準（条件を守る）"
    assert_select "#policy_select option", 2
  end

  test "重要な配置場所の待機に D の人を手で入れたら、交代で入ることを気をつけることに出す" do
    Post.destroy_all
    gate = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post", important: true)
    gate.post_activations.create!(active_date: Date.current)
    holder = Staff.create!(name: "ゲート担当")
    careful = Staff.create!(name: "大川", grade_override: "D")
    [ holder, careful ].each { |s| s.work_histories.create!(work_date: Date.current) }

    post daily_plan_rotation_path, params: { policy: "standard" }
    get rotation_path
    assert_select ".caution-list", text: /「正面ゲート」は重要な配置場所ですが、要注意（D）の大川さんが入ります。/
  end

  test "久しぶりに来た人には、手で付けた評価でも配置画面の名札に「久しぶり」の札を出す" do
    Post.destroy_all
    gate = Post.create!(name: "正面ゲート", required_count: 2, rotation_type: "single_post")
    gate.post_activations.create!(active_date: Date.current)
    back = Staff.create!(name: "戻り", grade_override: "S")
    back.work_histories.create!(work_date: Date.current - 100)
    regular = Staff.create!(name: "常連")
    regular.work_histories.create!(work_date: Date.current - 1)
    [ back, regular ].each { |s| s.work_histories.create!(work_date: Date.current) }

    post daily_plan_rotation_path, params: { policy: "standard" }
    get rotation_path
    assert_select ".slot-item", text: /戻り.*久しぶり（100日ぶり）/m
    assert_select ".return-badge", 1
  end

  test "配置のカードで、配置場所の名前からスタッフ向けの説明を開ける" do
    Post.destroy_all
    gate = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post", staff_guide: "入館証を確認")
    gate.post_activations.create!(active_date: Date.current)
    plain = Post.create!(name: "裏門", required_count: 1, rotation_type: "single_post")
    plain.post_activations.create!(active_date: Date.current)
    Staff.create!(name: "出勤一郎").work_histories.create!(work_date: Date.current)

    post daily_plan_rotation_path, params: { policy: "standard" }
    get rotation_path
    assert_select "[data-post-card='#{gate.id}'] h3 details.post-guide summary", text: "正面ゲート"
    assert_select "[data-post-card='#{gate.id}'] .post-guide-body", text: "入館証を確認"
    assert_select "[data-post-card='#{plain.id}'] h3", text: "裏門"
    assert_select "[data-post-card='#{plain.id}'] details.post-guide", false
  end

  # 配置場所か出勤の人(または両方)が無いまま自動配置を押したら、配置せずに足りないものを知らせる
  test "配置場所も出勤も無いときは、両方足りないと知らせて配置しない" do
    Post.create!(name: "正門", required_count: 1, rotation_type: "single_post")
    Staff.create!(name: "登録だけ")
    post daily_plan_rotation_url, params: { policy: "standard" }
    assert_redirected_to rotation_path
    assert_equal "本日の配置場所と出勤者が選ばれていません（赤い手順）。", flash[:alert]
    assert_empty WorkDay.find_by(date: Date.current)&.assignments.to_h

    # 戻った画面では、足りない2つの手順のカードが赤く光る
    follow_redirect!
    assert_select ".step.is-missing", count: 2
    assert_select ".step.is-missing .step-title", text: "配置場所を選ぶ"
    assert_select ".step.is-missing .step-title", text: "出勤者を選ぶ"
  end

  test "配置場所だけ足りないときは、配置場所のことだけ知らせる" do
    Post.create!(name: "正門", required_count: 1, rotation_type: "single_post")
    Staff.create!(name: "出勤太郎").work_histories.create!(work_date: Date.current)
    post daily_plan_rotation_url, params: { policy: "standard" }
    assert_equal "本日の配置場所が選ばれていません（赤い手順）。", flash[:alert]
  end

  test "出勤だけ足りないときは、出勤のことだけ知らせる" do
    Post.create!(name: "正門", required_count: 1, rotation_type: "single_post").post_activations.create!(active_date: Date.current)
    Staff.create!(name: "登録だけ")
    post daily_plan_rotation_url, params: { policy: "standard" }
    assert_equal "本日の出勤者が選ばれていません（赤い手順）。", flash[:alert]

    follow_redirect!
    assert_select ".step.is-missing .step-title", text: "出勤者を選ぶ"
    assert_select ".step.is-missing", count: 1

    # 開き直しても、出勤者を選ぶまでは赤いまま
    get rotation_path
    assert_select ".step.is-missing .step-title", text: "出勤者を選ぶ"
  end

  test "配置場所もスタッフも1つも登録が無いときは、登録が無いと短く知らせる" do
    Post.destroy_all # 配置場所が1つも無い
    SiteStaff.delete_all                   # この現場のスタッフが1人もいない
    post daily_plan_rotation_url, params: { policy: "standard" }
    assert_equal "配置場所がまだ登録されていません。スタッフがまだ登録されていません（赤い手順）。", flash[:alert]
  end

  test "配置場所が未登録で、出勤者だけ選ばれていないときは、それぞれを1行で知らせる" do
    Post.destroy_all
    Staff.create!(name: "登録だけ")
    post daily_plan_rotation_url, params: { policy: "standard" }
    assert_equal "配置場所がまだ登録されていません。本日の出勤者が選ばれていません（赤い手順）。", flash[:alert]
  end

  test "方針の説明はふだん畳んであり、開けば選んだ方針の説明が出る" do
    get rotation_url
    assert_select "#step3 details.policy-description-card:not([open]) summary", text: "方針の説明を見る"
    # JS が無くても、選ばれている方針の説明だけが見える
    assert_select ".policy-description-text[data-policy='standard']:not([hidden])", text: /標準（条件を守る）/
    assert_select ".policy-description-text[data-policy='balanced_pair'][hidden]", text: /A以上と C を組ませる/
    # 方針の選択と実行ボタンは畳まずに出す
    assert_select "#step3 select#policy_select"
    assert_select "#step3 input[type=submit][value='配置から時間割まで作る']"
    assert_select "input[type=submit][value='自動で配置する']", 0
  end

  test "手順は、今やる手順だけを大きく出し、済んだ手順は小さな札にする" do
    Post.create!(name: "正門", required_count: 1, rotation_type: "single_post").post_activations.create!(active_date: Date.current)
    Staff.create!(name: "出勤太郎").work_histories.create!(work_date: Date.current)
    get rotation_url
    assert_select "ol.steps li.steps-item", count: 3
    assert_select "ol.steps li.steps-item-wide", count: 1
    assert_select "ol.steps li.steps-item-wide .step.is-current .step-title", text: "配置から時間割まで作る"
    assert_select "ol.steps li:not(.steps-item-wide) .step.is-done", count: 2
    # 押せば各画面へ行ける
    assert_select ".step.is-done[href='#{posts_path}']"
    assert_select ".step.is-done[href='#{staffs_path}']"
  end

  test "足りなかった手順は、片方を済ませて戻ってきても、まだ済んでいないほうが赤いまま" do
    gate = Post.create!(name: "正門", required_count: 1, rotation_type: "single_post")
    staff = Staff.create!(name: "出勤太郎")
    post daily_plan_rotation_url, params: { policy: "standard" }
    follow_redirect!
    assert_select ".step.is-missing", count: 2

    # 配置場所だけ済ませて戻る(知らせはもう出ていない)
    gate.post_activations.create!(active_date: Date.current)
    get rotation_path
    assert_select ".step.is-missing", count: 1
    assert_select ".step.is-missing .step-title", text: "出勤者を選ぶ"

    # 出勤者も済ませたら、赤はなくなる
    staff.work_histories.create!(work_date: Date.current)
    get rotation_path
    assert_select ".step.is-missing", count: 0
  end

  test "足りなかった覚えは、ほかの日付では赤くしない" do
    Post.create!(name: "正門", required_count: 1, rotation_type: "single_post")
    post daily_plan_rotation_url, params: { policy: "standard" }
    patch work_date_path, params: { shift: "next" }
    get rotation_path
    assert_select ".step.is-missing", count: 0
  end

  test "必要人数の合計より出勤者が少ないときは、自動配置したうえで人数が足りないと知らせ、時間割を作る前にもう一度確かめる" do
    gate = Post.create!(name: "正門", required_count: 2, rotation_type: "single_post")
    gate.post_activations.create!(active_date: Date.current)
    east = Post.create!(name: "東門", required_count: 1, rotation_type: "single_post")
    east.post_activations.create!(active_date: Date.current)
    Staff.create!(name: "出勤一郎").work_histories.create!(work_date: Date.current)
    Staff.create!(name: "出勤二郎").work_histories.create!(work_date: Date.current)

    post daily_plan_rotation_url, params: { policy: "standard" }
    assert_equal "出勤者が1人足りません（必要 3人 ／ 出勤 2人）。人が入らない配置場所があります。", flash[:alert]
    assert WorkDay.find_by(date: Date.current).assignments.present?

    # 配置の画面で直して作り直すときも、もう一度確かめる
    get rotation_url
    assert_select ".shortage-note", text: /出勤者が1人足りません/
    assert_select "form[action=?] [data-turbo-confirm^=?]", generate_by_code_rotation_groups_path,
                  "出勤者が1人足りません（必要 3人 ／ 出勤 2人）。人が入らない配置場所があります。この配置（ドラッグで直した分も含む）で、本日の時間割を作り直します。"
  end

  test "人数が足りていれば、人数の警告は出さない" do
    gate = Post.create!(name: "正門", required_count: 1, rotation_type: "single_post")
    gate.post_activations.create!(active_date: Date.current)
    Staff.create!(name: "出勤一郎").work_histories.create!(work_date: Date.current)
    post daily_plan_rotation_url, params: { policy: "standard" }
    assert_nil flash[:alert]
    get rotation_url
    assert_select ".shortage-note", count: 0
  end
end
