require "test_helper"

# 「休憩が少なめの人」(RestHistoriesController)。責任者だけが、今の現場の分だけを見る
class RestHistoriesTest < ActionDispatch::IntegrationTest
  include RecordTestHelper

  setup do
    @today = Date.current
    @group = record_group("A班")
    @gate = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post", burden: 2.5)
    @suzuki = Staff.create!(name: "鈴木", employee_number: "S001")
    @tanaka = Staff.create!(name: "田中", employee_number: "S002")
    @sato = Staff.create!(name: "佐藤", employee_number: "S003")
  end

  # その日、班の人に 9:00 から持ち場1コマと、休憩を rest 分入れる
  def attend(date, rests, group: @group, post: @gate)
    rests.each do |staff, rest|
      record_slot(group, staff, "09:00", "10:00", date:, post:)
      record_slot(group, staff, "10:00", format("%02d:%02d", *(600 + rest).divmod(60)), date:, type: :rest) if rest.positive?
    end
  end

  test "ログインしていないと見られない" do
    get rest_history_url
    assert_redirected_to new_session_url
  end

  test "休憩が見込みより少ない人を少ない順に出し、名前を押すと日ごとの数字が開く" do
    attend(@today, { @suzuki => 0, @tanaka => 0, @sato => 0 })
    attend(@today - 1, { @suzuki => 0, @tanaka => 30, @sato => 90 })
    attend(@today - 2, { @suzuki => 0, @tanaka => 30, @sato => 90 })
    sign_in_as users(:one)

    get rest_history_url
    assert_response :success
    # 班の休憩 120分 ÷ 勤務 300分 = 4割。見込みは 鈴木(勤務60分) 24分・田中(90分) 36分・佐藤(150分) 60分。
    # 鈴木 −24×2 = −48、田中 −6×2 = −12。佐藤は多いので出ない
    names = css_select(".rest-history-name").map { |node| node.text.strip }
    assert_equal %w[鈴木 田中], names
    assert_select "#rest-history-#{@suzuki.id} .rest-history-diff", text: "直近2回で合計 48分 少ない"
    assert_select "#rest-history-#{@suzuki.id} .rest-history-meta", text: "負担度2以上 2コマ"
    # 日ごとの数字(新しい日から)
    rows = css_select("#rest-history-#{@suzuki.id} .rest-history-days tbody tr")
    assert_equal 2, rows.size
    assert_match(/#{Regexp.escape(ApplicationController.helpers.japanese_date_label(@today - 1))}.*A班.*0分.*24分.*−24分.*1コマ/m, rows.first.text)
    assert_select ".rest-history-note", text: /直近5回の出勤/
    assert_select ".rest-history-availability", text: "今は全部のプランで使えます（期間限定）"
    assert_no_match(/公平|最適|必ず/, response.body)
  end

  test "見出しはその人の出勤の回数で書く(5回そろっていれば5回)" do
    attend(@today, { @suzuki => 0, @tanaka => 0 })
    (1..5).each { |n| attend(@today - n, { @suzuki => 0, @tanaka => 30 }) }
    sign_in_as users(:one)

    get rest_history_url
    assert_select "#rest-history-#{@suzuki.id} .rest-history-meta", text: "負担度2以上 5コマ"
    assert_select "#rest-history-#{@suzuki.id} .rest-history-diff", text: /\A直近5回で合計/
  end

  test "誰も少なくないときと、時間割が無いときの文言" do
    sign_in_as users(:one)
    # 時間割の無い日(フィクスチャのコマは今日にある)
    patch work_date_path, params: { date: (@today + 30).iso8601 }
    get rest_history_url
    assert_select ".empty-state h3", text: /時間割がまだありません/
    patch work_date_path, params: { date: @today.iso8601 }

    attend(@today, { @suzuki => 0, @tanaka => 0 })
    attend(@today - 1, { @suzuki => 30, @tanaka => 30 })
    get rest_history_url
    assert_select ".empty-state h3", text: "直近5回で、休憩が見込みより少ない人はいません"
    assert_select ".rest-history-note", text: /初めて来た人は、比べる日がないので出ません/
  end

  test "全員が初めての人の日は、比べられる過去の出勤がまだないと出す" do
    attend(@today, { @suzuki => 0, @tanaka => 0 })
    sign_in_as users(:one)

    get rest_history_url
    assert_select ".empty-state h3", text: "比べられる過去の出勤がまだありません"
  end

  test "ほかの現場・ほかの会社の人は出ない(スタッフの ID を付けても)" do
    attend(@today, { @suzuki => 0, @tanaka => 0 })
    attend(@today - 1, { @suzuki => 0, @tanaka => 60 })
    others = [ sites(:two), sites(:other) ].map do |site|
      Current.set(site:) do
        group = record_group("#{site.id}の班")
        post = Post.create!(name: "#{site.id}の門", rotation_type: "single_post")
        a = Staff.create!(name: "ほかの人#{site.id}A", employee_number: "X#{site.id}A")
        b = Staff.create!(name: "ほかの人#{site.id}B", employee_number: "X#{site.id}B")
        attend(@today, { a => 0, b => 0 }, group:, post:)
        attend(@today - 1, { a => 0, b => 60 }, group:, post:)
        a
      end
    end
    sign_in_as users(:one)

    others.each do |other|
      get rest_history_url(staff_id: other.id)
      assert_response :success
      assert_no_match "ほかの人", response.body
      assert_select ".rest-history-name", text: /鈴木/
    end
  end

  test "時間割の画面にボタンがあり、共有リンクには一覧もボタンも出ない" do
    attend(@today, { @suzuki => 0, @tanaka => 0 })
    attend(@today - 1, { @suzuki => 0, @tanaka => 60 })
    sign_in_as users(:one)

    get board_rotation_groups_url
    assert_select ".header-actions a[href=?]", rest_history_path, text: "休憩が少なめの人"
    # 時間割の画面に負担度の印は出さない
    assert_select ".burden-skulls", count: 0

    post share_link_path
    token = WorkDay.find_by!(date: @today).share_token
    sign_out
    get shared_schedule_path(token)
    assert_response :success
    assert_no_match(/休憩が少なめ|見込みより|負担度/, response.body)
    assert_select ".burden-skulls", count: 0
  end
end
