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

  test "create runs auto assignment and redirects back to the rotation screen" do
    Post.create!(name: "正門", required_count: 1, rotation_type: "single_post").post_activations.create!(active_date: Date.current)
    Staff.create!(name: "出勤太郎").work_histories.create!(work_date: Date.current)
    post rotation_url, params: { policy: "standard" }
    assert_redirected_to rotation_path
    assert_match(/標準（条件を守る）/, flash[:notice])
  end

  test "a post switched from multi_post to single_post shows up as standalone, not still under its old circulating group" do
    staff = Staff.create!(name: "検証太郎", employee_number: "disp-1")
    staff.work_histories.create!(work_date: Date.current)

    post = Post.create!(name: "東園巡回", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園エリア")

    # ポスト編集画面と同じ経路(PostsController#update)で単独交代へ変更する
    patch post_url(post), params: { post: { name: post.name, required_count: post.required_count, rotation_type: "single_post", rotation_group_code: "" } }
    assert post.reload.rotation_group_code.nil?
    post.post_activations.create!(active_date: Date.current)

    post rotation_path, params: { policy: "standard" }
    get rotation_path
    assert_response :success

    assert_select ".cluster-title", text: "東園エリア", count: 0
    assert_select "[data-post-card='#{post.id}'] .pill", text: "単独"
  end

  test "自動配置の理由を保存し、手動で動かした人は「手動で変更」になる" do
    target = Post.create!(name: "理由検証ポスト", required_count: 1, rotation_type: "single_post")
    target.post_activations.create!(active_date: Date.current)
    staff = Staff.create!(name: "理由検証さん", staff_type: "アルバイト")
    staff.work_histories.create!(work_date: Date.current)

    post rotation_path, params: { policy: "standard" }
    work_day = WorkDay.find_by!(date: Date.current)
    holder = work_day.assignments[target.id.to_s].first
    assert work_day.assignment_notes.dig(target.id.to_s, "reasons", holder.to_s).present?

    patch rotation_path, params: { staff_id: holder, from_id: target.id.to_s, to_id: "unassigned" }, as: :json
    patch rotation_path, params: { staff_id: holder, from_id: "unassigned", to_id: target.id.to_s }, as: :json
    assert_equal [ "手動で変更" ], work_day.reload.assignment_notes.dig(target.id.to_s, "reasons", holder.to_s)

    get rotation_path
    assert_response :success
    assert_match "手動で変更", response.body
  end

  test "配置のカードに、点数の代わりに評価の札と配置場所の条件を出す" do
    Post.update_all(exception_only: true) # ほかの配置場所は使わない
    gate = Post.create!(name: "正面ゲート", required_count: 2, rotation_type: "single_post", important: true, min_a_count: 1)
    gate.post_activations.create!(active_date: Date.current)
    skilled = Staff.create!(name: "鈴木", staff_type: "アルバイト")
    90.times { |n| skilled.work_histories.create!(work_date: Date.current - 1 - n) }
    careful = Staff.create!(name: "要注意さん", staff_type: "社員", grade_override: "D")
    rookie = Staff.create!(name: "新人さん", staff_type: "社員")
    [ skilled, careful, rookie ].each { |s| s.work_histories.create!(work_date: Date.current) }

    post rotation_path, params: { policy: "standard" }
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
    assert_select "#{card} .assign-reason", text: /A以上が1人必要なため、A の鈴木さんを選択/
    assert_select ".slot-item .grade-badge-d", 1
    assert_select ".grade-legend", 1
    assert_no_match(/\d+点/, css_select(".rotation-main").text)
  end

  test "重要な配置場所に D の人を手で入れたら、気をつけることに出す" do
    Post.update_all(exception_only: true)
    gate = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post", important: true)
    gate.post_activations.create!(active_date: Date.current)
    careful = Staff.create!(name: "大川", grade_override: "D")
    careful.work_histories.create!(work_date: Date.current)

    post rotation_path, params: { policy: "standard" }
    patch rotation_path, params: { staff_id: careful.id, from_id: "unassigned", to_id: gate.id.to_s }, as: :json

    get rotation_path
    assert_select ".caution-list", text: /「正面ゲート」は重要な配置場所ですが、要注意（D）の大川さんが入ります。/
    assert_select "[data-post-card='#{gate.id}'] .pill-warn", text: "任せ方を確かめる"
  end

  test "以前の方針の名前で保存した日も、方針の選択肢は新しい名前で選ばれる" do
    WorkDay.find_or_create_by!(date: Date.current).update!(policy: "reserve_rookie", assignments: {})
    get rotation_path
    assert_select "#policy_select option[selected]", text: "標準（条件を守る）"
    assert_select "#policy_select option", 2
  end

  test "重要な配置場所の待機に D の人を手で入れたら、交代で入ることを気をつけることに出す" do
    Post.update_all(exception_only: true)
    gate = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post", important: true)
    gate.post_activations.create!(active_date: Date.current)
    holder = Staff.create!(name: "ゲート担当")
    careful = Staff.create!(name: "大川", grade_override: "D")
    [ holder, careful ].each { |s| s.work_histories.create!(work_date: Date.current) }

    post rotation_path, params: { policy: "standard" }
    get rotation_path
    assert_select ".caution-list", text: /「正面ゲート」は重要な配置場所ですが、要注意（D）の大川さんが入ります。/
  end

  test "久しぶりに来た人には、手で付けた評価でも配置画面の名札に「久しぶり」の札を出す" do
    Post.update_all(exception_only: true)
    gate = Post.create!(name: "正面ゲート", required_count: 2, rotation_type: "single_post")
    gate.post_activations.create!(active_date: Date.current)
    back = Staff.create!(name: "戻り", grade_override: "S")
    back.work_histories.create!(work_date: Date.current - 100)
    regular = Staff.create!(name: "常連")
    regular.work_histories.create!(work_date: Date.current - 1)
    [ back, regular ].each { |s| s.work_histories.create!(work_date: Date.current) }

    post rotation_path, params: { policy: "standard" }
    get rotation_path
    assert_select ".slot-item", text: /戻り.*久しぶり（100日ぶり）/m
    assert_select ".return-badge", 1
  end

  test "配置のカードで、配置場所の名前からスタッフ向けの説明を開ける" do
    Post.update_all(exception_only: true)
    gate = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post", staff_guide: "入館証を確認")
    gate.post_activations.create!(active_date: Date.current)
    plain = Post.create!(name: "裏門", required_count: 1, rotation_type: "single_post")
    plain.post_activations.create!(active_date: Date.current)
    Staff.create!(name: "出勤一郎").work_histories.create!(work_date: Date.current)

    post rotation_path, params: { policy: "standard" }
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
    post rotation_url, params: { policy: "standard" }
    assert_redirected_to rotation_path
    assert_match "配置場所と出勤者の両方が足りません", flash[:alert]
    assert_match "の配置場所が選ばれていません", flash[:alert]
    assert_match "の出勤者が選ばれていません", flash[:alert]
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
    post rotation_url, params: { policy: "standard" }
    assert_match "の配置場所が選ばれていません", flash[:alert]
    assert_no_match "出勤者", flash[:alert]
  end

  test "出勤だけ足りないときは、出勤のことだけ知らせる" do
    Post.create!(name: "正門", required_count: 1, rotation_type: "single_post").post_activations.create!(active_date: Date.current)
    Staff.create!(name: "登録だけ")
    post rotation_url, params: { policy: "standard" }
    assert_match "の出勤者が選ばれていません", flash[:alert]
    assert_no_match "配置場所", flash[:alert]

    follow_redirect!
    assert_select ".step.is-missing .step-title", text: "出勤者を選ぶ"
    assert_select ".step.is-missing", count: 1

    # もう一度開き直したら、光らせるのはやめる
    get rotation_path
    assert_select ".step.is-missing", count: 0
  end
end
