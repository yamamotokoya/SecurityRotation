require "test_helper"

# 配置の画面の「気をつけること」には、配置場所のカードに出ている知らせを全部集める
class RotationCautionsTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    PostActivation.delete_all # ほかの配置場所はこの日は使わない
    @east = Post.create!(name: "東門", required_count: 2, rotation_type: "single_post")
    @west = Post.create!(name: "西門", required_count: 2, rotation_type: "single_post")
    [ @east, @west ].each { |post| post.post_activations.create!(active_date: Date.current) }
    @staffs = %w[一郎 二郎 三郎 四郎].map { |name| Staff.create!(name: name).tap { |s| s.work_histories.create!(work_date: Date.current) } }
    post daily_plan_rotation_path, params: { policy: "standard" }
    @work_day = WorkDay.find_by!(date: Date.current)
  end

  def set_warnings(warnings_by_post)
    notes = @work_day.assignment_notes.deep_dup
    warnings_by_post.each do |post, warnings|
      (notes[post.id.to_s] ||= { "reasons" => {}, "warnings" => [] })["warnings"] = warnings
    end
    @work_day.update!(assignment_notes: notes)
  end

  test "カードに知らせがある日は、気をつけることにも配置場所の名前つきで出る" do
    set_warnings(@east => [ "この配置場所の経験者がいないため、初めての人だけの組み合わせです" ])
    get rotation_path

    assert_select "#post-card-#{@east.id} .assign-warnings", text: /初めての人だけの組み合わせです/
    assert_select ".caution-list li", text: /東門.*この配置場所の経験者がいないため、初めての人だけの組み合わせです。/m
    # 押すとそのカードへ飛ぶ
    assert_select ".caution-list a.caution-place[href='#post-card-#{@east.id}']", text: "東門"
    assert_select ".caution-ok", count: 0
  end

  test "同じ知らせが2つのカードにあるときは1行にまとめ、両方の配置場所の名前を添える" do
    message = "B以上の人が残っていないため、C・D だけの組み合わせです"
    set_warnings(@east => [ message ], @west => [ message ])
    get rotation_path

    assert_select ".caution-list li", text: /C・D だけの組み合わせです/, count: 1
    assert_select ".caution-list a.caution-place", text: "東門"
    assert_select ".caution-list a.caution-place", text: "西門"
  end

  test "自動配置の「A以上が足りません」と、今の顔ぶれで数えた同じ知らせは重ねない" do
    @east.update!(min_a_count: 1)
    set_warnings(@east => [ "A以上が足りません（必要 1人・今 0人）" ])
    get rotation_path

    assert_select ".caution-list li", text: /A以上が足りません（必要 1人・今 0人）/, count: 1
  end

  test "自動配置のときと今とで A以上の数が違っても、今の数の知らせだけを出す(カードにも古い数は出さない)" do
    @east.update!(min_a_count: 2)
    # 自動配置のときは1人足りなかったが、そのあと手動で動かして今は2人足りない
    set_warnings(@east => [ "A以上が足りません（必要 2人・今 1人）" ])
    get rotation_path

    assert_select ".caution-list li", text: /A以上が足りません/, count: 1
    assert_select ".caution-list li", text: /A以上が足りません（必要 2人・今 0人）/
    assert_select "#post-card-#{@east.id} .assign-warnings", count: 0
    assert_select "#post-card-#{@east.id} .post-card-meta", text: /A以上 2人（今 0人）/
  end

  test "手動で動かして A以上が足りたあとは、自動配置のときの不足の知らせを出さない" do
    set_warnings(@east => [ "A以上が足りません（必要 1人・今 0人）" ]) # 今は min_a_count 0 で足りている
    get rotation_path

    assert_select ".caution-list li", text: /A以上が足りません/, count: 0
    assert_select "#post-card-#{@east.id} .assign-warnings", count: 0
  end

  test "一緒にできない組み合わせが同じ配置場所にいるときも出す" do
    pair = @work_day.assignments[@east.id.to_s].map { |id| Staff.find(id) }
    NgPair.create!(staff: pair.first, ng_staff: pair.last, reason: "口論")
    get rotation_path

    assert_select ".caution-list li", text: /東門.*一緒にできない組み合わせ（.+さんと.+さん・口論）が入っています。/m
  end

  test "人数が足りないカードも、気をつけることに出す" do
    @east.update!(required_count: 3)
    # 自動配置はやり直さない(カードも気をつけることも、今の顔ぶれで数える)
    get rotation_path

    assert_select "#post-card-#{@east.id} .pill-warn", text: "1人足りない"
    assert_select ".caution-list li", text: /東門.*1人足りません。/m
  end

  test "カードに知らせが無いときだけ「気になるところはありません」と出す" do
    # 1人ずつの持ち場にして、残りの人が休憩を回せるようにする(休憩0の知らせを出さない)
    [ @east, @west ].each { |post| post.update!(required_count: 1) }
    post daily_plan_rotation_path, params: { policy: "standard" }
    @work_day.reload
    set_warnings(@east => [], @west => [])
    get rotation_path

    assert_select ".assign-warnings", count: 0
    assert_select ".caution-list .caution-ok", text: /気になるところはありません/
    assert_select ".caution-list li", count: 1
  end
end
