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

  test "一番下に紹介が出て、紹介ページへ utm_source=share で送る(トークンは入れない)。会社の設定で消せる" do
    work_day = WorkDay.for(Date.current).tap(&:issue_share_token!)
    token = work_day.share_token

    get shared_schedule_url(token)
    landing_link = landing_url(utm_source: "share")
    assert_equal "http://www.example.com/?utm_source=share", landing_link
    assert_select ".shared-footer a[href=?][rel~=noreferrer]", landing_link, text: "ローテポン"
    assert_select ".shared-footer a" do |links|
      links.each do |link|
        assert_not_includes link["href"], token
        assert_not_includes link["href"], "/s/"
        assert_not_includes link["href"], "共有太郎"
      end
    end
    # 個人の申し込みを閉じている間(本番で SIGNUP_ENABLED が無い)も、紹介ページへは送る
    Rails.env.stub(:production?, true) do
      get shared_schedule_url(token)
      assert_select ".shared-footer a[href=?]", landing_link
    end

    organizations(:one).update!(show_share_footer: false)
    get shared_schedule_url(token)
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
    # 開け閉めは details/summary だけ(JS に頼らない。ページの JS は今のコマの色を置き直すものだけ)
    assert_select "script", count: 1
    assert_select "script", text: /post-guide|details/, count: 0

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

  test "ほかの表(別の配置場所)に入っている時間は、空白にせず薄く持ち場名を出す" do
    other_group = RotationGroup.create!(name: "池之端門", rotation_type: "single_post",
      start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("09:00"), slot_duration_minutes: 30)
    other_post = Post.create!(name: "池之端門", required_count: 1, rotation_type: "single_post")
    other_group.posts << other_post
    # 共有太郎の 08:30 は、正門の表ではなく池之端門の表に入っている
    moved = @group.slots_on(Date.current).find_by!(staff: @staff, start_time: Time.zone.parse("08:30"))
    moved.update!(rotation_group: other_group, post: other_post, slot_type: :duty)

    get shared_schedule_path(issue_link)
    assert_response :success
    main_table = css_select(".shared-group").find { |section| section.at_css("h2").text == "共有検証グループ" }
    assert_match(/池之端門\s*ほかの持ち場/, main_table.at_css(".shared-elsewhere-cell").text)
    # 管理者向けの情報(評価・NG)は出さない
    assert_no_match(/要注意|NG/, main_table.text)
  end

  test "表の上に、色の意味の見本を文字つきで出す" do
    get shared_schedule_path(issue_link)
    assert_select ".shared-legend li", text: /持ち場/
    assert_select ".shared-legend li", text: /休憩/
    assert_select ".shared-legend li", text: /待機/
    assert_select ".shared-legend li", text: /ほかの持ち場/
  end

  test "名前を選ぶ欄は、古いスマホでも動く submit で切り替え、押して切り替える「表示する」ボタンも出す" do
    get shared_schedule_path(issue_link)
    assert_select "form.shared-staff-picker[method=get]" do
      assert_select "select#staff_id[name=staff_id][onchange=?]", "this.form.submit()"
      assert_select "input[type=submit][value=?]", "表示する"
      # ボタンの名前を送らない(URL が ?staff_id= だけになるように)
      assert_select "input[type=submit][name]", count: 0
    end
    assert_no_match "requestSubmit", response.body
  end

  test "「表示する」で送った形(?staff_id=)で開くと、その人の1日だけになる" do
    token = issue_link
    get shared_schedule_path(token, staff_id: @other.id)
    assert_select "h2", text: "共有花子 さんの1日"
    assert_select "select#staff_id option[selected][value=?]", @other.id.to_s
  end

  test "夜勤で前の日の表(翌朝のコマ)に入っている時間も、ほかの持ち場として出す" do
    night_group = RotationGroup.create!(name: "夜間巡回", rotation_type: "single_post",
      start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("09:00"), slot_duration_minutes: 30)
    night_post = Post.create!(name: "夜間巡回", required_count: 1, rotation_type: "single_post")
    night_group.posts << night_post
    # 前の日の夜勤の「翌08:30〜翌09:00」は、今日の 08:30〜09:00 と同じ時間
    moved = @group.slots_on(Date.current).find_by!(staff: @staff, start_time: Time.zone.parse("08:30"))
    moved.update!(rotation_group: night_group, post: night_post, work_date: Date.current - 1, next_day: true)

    get shared_schedule_path(issue_link)
    main_table = css_select(".shared-group").find { |section| section.at_css("h2").text == "共有検証グループ" }
    assert_match(/夜間巡回\s*前の日のほかの持ち場/, main_table.at_css(".shared-elsewhere-cell").text)
  end

  # 別の現場(同じ会社の sites(:two) / ほかの会社の sites(:other))の時間割に、共有太郎の 08:30〜09:00 を入れる
  def put_staff_on_site(site, group_name:, post_name:, staff: @staff, work_date: Date.current, start: "08:30", finish: "09:00", next_day: false)
    Current.set(site: site) do
      group = RotationGroup.create!(name: group_name, rotation_type: "single_post",
        start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("09:00"), slot_duration_minutes: 30)
      post = Post.create!(name: post_name, required_count: 1, rotation_type: "single_post")
      group.posts << post
      ScheduleSlot.create!(rotation_group: group, staff: staff, post: post, slot_type: :duty, work_date: work_date,
        start_time: Time.zone.parse(start), end_time: Time.zone.parse(finish), next_day: next_day)
    end
  end

  def free_staff_at_0830
    @group.slots_on(Date.current).find_by!(staff: @staff, start_time: Time.zone.parse("08:30")).destroy!
  end

  def main_table
    css_select(".shared-group").find { |section| section.at_css("h2").text == "共有検証グループ" }
  end

  test "同じ会社の別の現場に入っている時間は「別の現場」とだけ出し、現場名・配置場所名・班名は出さない" do
    free_staff_at_0830
    put_staff_on_site(sites(:two), group_name: "応援先の班", post_name: "応援先の東口")
    token = issue_link

    get shared_schedule_path(token)
    assert_response :success
    assert_equal [ "別の現場" ], main_table.css(".shared-other-site").map { |cell| cell.text.strip }
    assert_select ".shared-legend li", text: /別の現場/
    assert_no_match(/応援先の班|応援先の東口|#{sites(:two).name}/, response.body)

    # 名前を選んだ1日の流れにも、その時間を「別の現場」と出す
    get shared_schedule_path(token, staff_id: @staff.id)
    assert_select ".shared-timeline-item", count: 2
    assert_select ".shared-timeline-other-site .shared-timeline-time", text: "08:30〜09:00"
    assert_select ".shared-timeline-other-site .shared-timeline-place", text: "別の現場"
    assert_no_match(/応援先の班|応援先の東口|#{sites(:two).name}/, response.body)
  end

  test "夜勤で前の日の別の現場(翌朝のコマ)に入っている時間も「別の現場」と出す" do
    free_staff_at_0830
    put_staff_on_site(sites(:two), group_name: "応援先の夜勤", post_name: "応援先の巡回", work_date: Date.current - 1, next_day: true)

    get shared_schedule_path(issue_link)
    assert_equal [ "別の現場" ], main_table.css(".shared-other-site").map { |cell| cell.text.strip }
  end

  test "ほかの会社の現場のコマは混ぜない(空きのまま)" do
    free_staff_at_0830
    # 本来は起きないが、ほかの会社の現場に同じスタッフの id のコマがあっても出さない
    put_staff_on_site(sites(:other), group_name: "よその会社の班", post_name: "よその会社の門")

    get shared_schedule_path(issue_link)
    assert_response :success
    assert_select ".shared-other-site", false
    assert_select ".shared-elsewhere-cell", false
    assert_no_match(/よその会社の班|よその会社の門|#{sites(:other).name}/, response.body)

    get shared_schedule_path(issue_link, staff_id: @staff.id)
    assert_select ".shared-timeline-other-site", false
  end

  test "同じ現場のほかの持ち場は今どおり「ほかの持ち場」と出し、別の現場とは書かない" do
    other_group = RotationGroup.create!(name: "池之端門", rotation_type: "single_post",
      start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("09:00"), slot_duration_minutes: 30)
    other_post = Post.create!(name: "池之端門", required_count: 1, rotation_type: "single_post")
    other_group.posts << other_post
    @group.slots_on(Date.current).find_by!(staff: @staff, start_time: Time.zone.parse("08:30"))
          .update!(rotation_group: other_group, post: other_post)
    # 同じ時間に別の現場のコマがあっても(二重)、同じ現場の持ち場を先に出す
    put_staff_on_site(sites(:two), group_name: "応援先の班", post_name: "応援先の東口")

    get shared_schedule_path(issue_link)
    assert_match(/池之端門\s*ほかの持ち場/, main_table.at_css(".shared-elsewhere-cell").text)
    assert_select ".shared-group .shared-other-site", false
  end

  test "「別の現場」の見本は、表に実際に「別の現場」が出るときだけ出す(次の日の重ならないコマだけなら出さない)" do
    free_staff_at_0830
    put_staff_on_site(sites(:two), group_name: "応援先の班", post_name: "応援先の東口", work_date: Date.current + 1)

    get shared_schedule_path(issue_link)
    assert_response :success
    assert_select ".shared-other-site", false
    assert_select ".shared-legend li", text: /別の現場/, count: 0
    assert_select ".shared-legend li", text: /ほかの持ち場/
  end

  test "時刻の書き方: 前の日は「前日」、次の日は「翌」、その次の日は「翌々」(1日ずれない)" do
    controller = SharedSchedulesController.new
    date = Date.new(2026, 11, 13)
    controller.instance_variable_set(:@work_day, WorkDay.new(date:))
    label = ->(day, hh, mm) { controller.send(:day_time_label, ShiftClock.at(date + day, hh * 60 + mm)) }

    assert_equal "前日22:00", label.(-1, 22, 0)
    assert_equal "08:30", label.(0, 8, 30)
    assert_equal "翌06:00", label.(1, 6, 0)
    assert_equal "翌々06:00", label.(2, 6, 0)
  end

  test "今のコマ: 表の行と「○○さんの1日」の項目に印が付き、1分ごとに移すための時刻も入る。ほかの時間には付かない" do
    token = issue_link
    now_row = ShiftClock.at(Date.current, 8 * 60 + 30)...ShiftClock.at(Date.current, 9 * 60)

    travel_to(ShiftClock.at(Date.current, 8 * 60 + 45)) do
      get shared_schedule_path(token)
      assert_select ".shared-matrix-table tbody tr.is-now", count: 1
      assert_select ".shared-matrix-table tbody tr.is-now[aria-current=time][data-now-from='#{now_row.begin.to_i * 1000}'][data-now-to='#{now_row.end.to_i * 1000}'] .shared-time", text: "08:30〜09:00"
      assert_equal css_select(".shared-matrix-table tbody tr").size, css_select(".shared-matrix-table tbody tr[data-now-from]").size
      # 古いスマホでも動く書き方の、小さな JS で置き直す
      assert_select "script", text: /data-now-from/

      get shared_schedule_path(token, staff_id: @staff.id)
      assert_select ".shared-timeline-item.is-now", count: 1
      assert_select ".shared-timeline-item.is-now .shared-timeline-time", text: "08:30〜09:00"
    end

    travel_to(ShiftClock.at(Date.current, 12 * 60)) do
      get shared_schedule_path(token)
      assert_select ".is-now", count: 0
      assert_select "[aria-current]", count: 0
    end
  end
end
