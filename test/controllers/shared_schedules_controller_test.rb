require "test_helper"

class SharedSchedulesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @group = RotationGroup.create!(name: "共有検証グループ", rotation_type: "single_post",
      start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("09:00"), slot_duration_minutes: 30)
    @post = Post.create!(name: "正門", required_count: 1, rotation_type: "single_post")
    @group.posts << @post
    @staff = Staff.create!(name: "共有太郎", employee_number: "SECRET-0042", grade_override: "D")
    @other = Staff.create!(name: "共有花子", employee_number: "SECRET-0043")
    @group.set_staffs_on!(Date.current, [ @staff.id, @other.id ])
    RotationScheduleGenerator.new(@group, date: Date.current).call
  end

  def issue_link
    sign_in_as users(:one)
    post share_link_path
    sign_out
    WorkDay.find_by!(date: Date.current).share_token
  end

  test "管理者が発行したリンクは、ログインしていなくても見られる" do
    token = issue_link
    assert token.present?

    get shared_schedule_path(token)
    assert_response :success
    assert_match "共有検証グループ", response.body
    assert_match "共有太郎", response.body
    assert_match "正門", response.body
  end

  test "共有ページに社員番号やスコアは表示しない" do
    get shared_schedule_path(issue_link)
    assert_no_match "SECRET-0042", response.body
    assert_no_match "スコア", response.body
  end

  test "共有ページに評価(S〜D)や久しぶりの札は出さない" do
    @other.work_histories.create!(work_date: Date.current - 200) # 久しぶりに来た人
    token = issue_link

    [ shared_schedule_path(token), shared_schedule_path(token, staff_id: @staff.id) ].each do |path|
      get path
      assert_response :success
      %w[要注意 リーダー 評価 新人 慣れてきた 一人前 久しぶり grade-badge return-badge grade-legend].each do |word|
        assert_no_match word, response.body, "#{path} に「#{word}」が出ている"
      end
    end
  end

  test "名前を選ぶと、その人の1日の流れだけを表示する" do
    get shared_schedule_path(issue_link, staff_id: @staff.id)
    assert_response :success
    assert_select "h2", text: "共有太郎 さんの1日"
    assert_select ".shared-timeline-item", count: 2
    assert_select ".shared-timeline-time", text: "08:00〜08:30"
  end

  test "再発行すると古いリンクは見られなくなる" do
    old_token = issue_link
    new_token = issue_link
    assert_not_equal old_token, new_token

    get shared_schedule_path(old_token)
    assert_response :not_found

    get shared_schedule_path(new_token)
    assert_response :success
  end

  test "存在しないトークンは404" do
    get shared_schedule_path("nonexistent")
    assert_response :not_found
  end

  test "発行していない日付の時間割は共有されない(別の日付のリンクで今日分が見えない)" do
    sign_in_as users(:one)
    patch work_date_path, params: { shift: "next" }
    post share_link_path
    tomorrow_token = WorkDay.find_by!(date: Date.current.tomorrow).share_token
    sign_out

    get shared_schedule_path(tomorrow_token)
    assert_response :success
    assert_match "この日の時間割はまだ作成されていません", response.body
    assert_nil WorkDay.find_by(date: Date.current)&.share_token
  end

  test "古い iPhone の Safari でも共有ページを開ける(管理画面は新しいブラウザに限る)" do
    token = issue_link
    old_safari = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_3_1 like Mac OS X) AppleWebKit/605.1.15 " \
                 "(KHTML, like Gecko) Version/16.3 Mobile/15E148 Safari/604.1"

    get shared_schedule_path(token), headers: { "User-Agent" => old_safari }
    assert_response :success
    assert_includes response.body, "共有太郎"

    get new_session_path, headers: { "User-Agent" => old_safari }
    assert_response :not_acceptable
  end

  test "一番下に紹介が出て、会社の設定で消せる。申し込みを閉じている間はリンクを付けない" do
    work_day = WorkDay.for(Date.current).tap(&:issue_share_token!)

    get shared_schedule_url(work_day.share_token)
    assert_select ".shared-footer a[href=?]", signup_url

    Rails.env.stub(:production?, true) do
      get shared_schedule_url(work_day.share_token)
      assert_select ".shared-footer", text: /ローテポン/
      assert_select ".shared-footer a", false
    end

    organizations(:one).update!(show_share_footer: false)
    get shared_schedule_url(work_day.share_token)
    assert_select ".shared-footer", false
  end

  test "配置場所の名前を押すと、スタッフ向けの説明が開く(説明が空なら普通の文字)" do
    @post.update!(staff_guide: "入口で入館証を確認。\n無線は2ch", notes: "責任者だけのメモ")
    token = issue_link

    get shared_schedule_path(token)
    assert_response :success
    # 同じ配置場所がコマごとに出る。id に頼らず、どれもそれぞれ開ける
    assert_select "details.post-guide", minimum: 2
    assert_select "details.post-guide summary.post-guide-name", text: "正門"
    assert_select "details.post-guide .post-guide-body", text: /入口で入館証を確認。/
    assert_select "details.post-guide .post-guide-body br"
    assert_select "details.post-guide[id]", false
    assert_no_match "責任者だけのメモ", response.body
    assert_no_match(/<script\b/, response.body)

    get shared_schedule_path(token, staff_id: @staff.id)
    assert_select ".shared-timeline-item details.post-guide summary", text: "正門"
    assert_no_match "責任者だけのメモ", response.body

    @post.update!(staff_guide: "")
    get shared_schedule_path(token)
    assert_select "details.post-guide", false
    assert_match "正門", response.body
  end

  test "スタッフ向けの説明の HTML は文字として出す" do
    @post.update!(staff_guide: "<script>alert(1)</script><b>太字</b>")
    get shared_schedule_path(issue_link)
    assert_select ".post-guide-body script", false
    assert_select ".post-guide-body b", false
    assert_match "&lt;script&gt;alert(1)&lt;/script&gt;", response.body
  end

  test "印刷ではスタッフ向けの説明を出さない" do
    css = Rails.root.join("app/assets/stylesheets/application.css").read
    print_block = css[/@media print \{.*?\n\}/m]
    assert_match ".post-guide-body", print_block
  end
end
