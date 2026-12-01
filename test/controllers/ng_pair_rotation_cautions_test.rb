require "test_helper"

# 休憩回しが「ローテーションごと」の現場で、NGペアの2人が同じローテーションに入るとき、
# 配置の画面の「気をつけること」に出す(自動で分けられなかったとき・手動で動かしたとき)
class NgPairRotationCautionsTest < ActionDispatch::IntegrationTest
  MESSAGE = /NGペアの青木さんと坂井さんが同じローテーション「東園」に入っています。/

  setup do
    sign_in_as users(:one)
    sites(:one).update!(shared_relief: false)
    PostActivation.delete_all # ほかの配置場所はこの日は使わない
    @east1, @east2 = %w[東1 東2].map do |name|
      Post.create!(name:, required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園")
        .tap { |post| post.post_activations.create!(active_date: Date.current) }
    end
    @aoki, @sakai, @chida = %w[青木 坂井 千田].map { |name| Staff.create!(name:).tap { |s| s.work_histories.create!(work_date: Date.current) } }
    NgPair.create!(staff: @aoki, ng_staff: @sakai)
  end

  def work_day = WorkDay.find_by!(date: Date.current)

  test "自動で分けられず同じローテーションに入ったときは、名札の配置場所つきで出す" do
    @chida.work_histories.destroy_all # 出勤は青木さんと坂井さんだけ
    post daily_plan_rotation_path, params: { policy: "standard" }
    get rotation_path

    assert_select ".caution-list li", text: MESSAGE, count: 1
    assert_select ".caution-list li a.caution-place", text: "東1"
    assert_select ".caution-list li a.caution-place", text: "東2"
  end

  test "休憩回しで同じローテーションに入るしかないときも出す" do
    post daily_plan_rotation_path, params: { policy: "standard" }
    assert_equal [ @chida.id ], work_day.assignments[@east2.id.to_s].map(&:to_i) # 坂井さんは名札では分けた
    get rotation_path

    assert_select ".caution-list li", text: MESSAGE, count: 1
  end

  test "手動で同じローテーションに入れたときも出す。全体で回す現場では出さない" do
    post daily_plan_rotation_path, params: { policy: "standard" }
    work_day.update!(assignments: { @east1.id.to_s => [ @aoki.id ], @east2.id.to_s => [ @sakai.id ] }, unassigned_staff_ids: [ @chida.id ])
    get rotation_path
    assert_select ".caution-list li", text: MESSAGE, count: 1

    sites(:one).update!(shared_relief: true)
    get rotation_path
    assert_select ".caution-list li", text: MESSAGE, count: 0
  end
end
