require "test_helper"

# スタッフからの報告(匿名可): スタッフは共有リンクの画面からログインなしで送り、
# 責任者・管理者だけが今の現場の分を一覧で見る。受け付けは現場ごとのオン・オフ(初めはオフ)
class StaffReportsTest < ActionDispatch::IntegrationTest
  setup do
    @token = share_token_for(sites(:one))
  end

  def share_token_for(site)
    Current.set(site:) do
      work_day = WorkDay.for(Date.current)
      work_day.issue_share_token!
      work_day.share_token
    end
  end

  def enable!(site = sites(:one)) = site.update!(staff_reports_enabled: true)

  def send_report(body: "東口の手すりがぐらついていた", name: nil, token: @token, ip: "198.51.100.7")
    post shared_report_path(token), params: { staff_report: { body:, reporter_name: name } }, env: { "REMOTE_ADDR" => ip }
  end

  def report_in(site, **attrs)
    Current.set(site:) { StaffReport.create!(body: "報告", **attrs) }
  end

  # --- 送る(スタッフ・ログインなし) ---

  test "初めはオフで、共有リンクの画面に入口が出ず、送る画面も送信も受け付けない" do
    assert_not sites(:one).staff_reports_enabled?

    get shared_schedule_path(@token)
    assert_response :success
    assert_select "a[href=?]", shared_report_path(@token), count: 0

    get shared_report_path(@token)
    assert_response :not_found
    assert_match "今は報告を受け付けていません", response.body
    assert_select "form", count: 0

    assert_no_difference -> { StaffReport.unscoped.count } do
      send_report
    end
    assert_response :not_found
  end

  test "オンのときは、共有リンクの画面に入口が出て、ログインなしで送れる" do
    enable!
    get shared_schedule_path(@token)
    assert_select "a[href=?]", shared_report_path(@token), minimum: 1
    assert_match "報告する", response.body

    get shared_report_path(@token)
    assert_response :success
    assert_match "どんな小さなことでも書いてください", response.body
    assert_match "名前は書かなくても送れます", response.body
    assert_match "書かなければ「匿名」として届き、責任者・管理者に名前は伝わりません。", response.body
    assert_select "textarea[name=?][maxlength=?]", "staff_report[body]", StaffReport::BODY_MAX.to_s
    assert_select "input[type=submit][value=?].btn-primary", "送る"

    assert_difference -> { StaffReport.unscoped.count }, 1 do
      send_report(name: "  山本  ")
    end
    assert_redirected_to shared_report_path(@token)
    follow_redirect!
    assert_match "送りました。ありがとうございます。", response.body

    report = StaffReport.unscoped.last
    assert_equal sites(:one), report.site
    assert_equal "東口の手すりがぐらついていた", report.body
    assert_equal "山本", report.reporter_name
    assert_equal Date.current, report.work_date
    assert_nil report.checked_at
  end

  test "名前を書かなければ匿名として届く" do
    enable!
    send_report(name: "   ")
    report = StaffReport.unscoped.last
    assert_nil report.reporter_name
    assert_equal "匿名", report.display_name
  end

  test "送り元の IP アドレスはそのまま残さず、変換した値で残す" do
    enable!
    send_report(ip: "198.51.100.7")
    report = StaffReport.unscoped.last
    assert report.ip_digest.present?
    assert_not_includes report.ip_digest, "198.51.100.7"
    assert_equal StaffReport.digest_ip("198.51.100.7"), report.ip_digest
  end

  test "作り直した古いリンクや、でたらめなリンクからは送れない" do
    enable!
    old_token = @token
    new_token = share_token_for(sites(:one))
    assert_not_equal old_token, new_token

    assert_no_difference -> { StaffReport.unscoped.count } do
      send_report(token: old_token)
      assert_response :not_found
      send_report(token: "nai-token")
      assert_response :not_found
    end
    get shared_report_path(old_token)
    assert_response :not_found

    send_report(token: new_token)
    assert_redirected_to shared_report_path(new_token)
  end

  test "ほかの現場のリンクから送ると、その現場に届く(リンクの現場がオフなら届かない)" do
    enable!(sites(:two))
    token_two = share_token_for(sites(:two))
    send_report(token: token_two)
    assert_equal sites(:two), StaffReport.unscoped.last.site

    assert_no_difference -> { StaffReport.unscoped.count } do
      send_report(token: share_token_for(sites(:other)))
    end
  end

  test "同じ送り元からは10分に3件まで。超えたら書いた文章を残して知らせる" do
    enable!
    3.times { send_report }
    assert_equal 3, StaffReport.unscoped.count

    send_report(body: "4件目の報告")
    assert_response :too_many_requests
    assert_match "10分ほどあけてから、もう一度送ってください", response.body
    assert_select "textarea[name=?]", "staff_report[body]", text: "4件目の報告"
    assert_equal 3, StaffReport.unscoped.count

    # ほかの送り元からは送れる
    send_report(ip: "203.0.113.9")
    assert_equal 4, StaffReport.unscoped.count

    travel 11.minutes do
      send_report
      assert_redirected_to shared_report_path(@token)
    end
    assert_equal 5, StaffReport.unscoped.count
  end

  test "IPv6 は /64 に丸めて数える(末尾を変えても同じ送り元)" do
    enable!
    3.times { |i| send_report(ip: "2001:db8:1:2::#{i + 1}") }
    send_report(ip: "2001:db8:1:2:ffff:ffff:ffff:ffff")
    assert_response :too_many_requests
    assert_equal 3, StaffReport.unscoped.count

    send_report(ip: "2001:db8:1:3::1") # となりの /64 は別の送り元
    assert_redirected_to shared_report_path(@token)
  end

  test "送り元に関係なく、1つの現場には1時間で30件まで(ほかの現場は止めない)" do
    enable!
    enable!(sites(:two))
    Current.set(site: sites(:one)) do
      travel_to(61.minutes.ago) { StaffReport.create!(body: "1時間より前") }
      29.times { StaffReport.create!(body: "報告", ip_digest: "digest-#{_1}") }
    end

    send_report(ip: "192.0.2.10")
    assert_redirected_to shared_report_path(@token)
    assert_equal 31, StaffReport.unscoped.where(site: sites(:one)).count

    send_report(body: "31件目", ip: "192.0.2.11")
    assert_response :too_many_requests
    assert_match "10分ほどあけてから、もう一度送ってください", response.body
    assert_select "textarea[name=?]", "staff_report[body]", text: "31件目"
    assert_equal 31, StaffReport.unscoped.where(site: sites(:one)).count

    send_report(token: share_token_for(sites(:two)), ip: "192.0.2.12")
    assert_equal 1, StaffReport.unscoped.where(site: sites(:two)).count
  end

  test "本文は1000字まで。空では送れない" do
    enable!
    send_report(body: "あ" * StaffReport::BODY_MAX)
    assert_redirected_to shared_report_path(@token)

    assert_no_difference -> { StaffReport.unscoped.count } do
      send_report(body: "あ" * (StaffReport::BODY_MAX + 1))
      assert_response :unprocessable_content
      assert_match "報告は#{StaffReport::BODY_MAX}字までにしてください", response.body

      send_report(body: " \n ")
      assert_response :unprocessable_content
      assert_match "報告を書いてください", response.body

      # 画面を通さない形の送信でも落ちない
      post shared_report_path(@token), params: { staff_report: "文字列" }
      assert_response :unprocessable_content
    end
  end

  test "ログインなしでも送信の確かめ(CSRF)を通す。確かめに失敗したら書いた文章を残してもう一度送ってもらう" do
    enable!
    ActionController::Base.allow_forgery_protection = true

    assert_no_difference -> { StaffReport.unscoped.count } do
      post shared_report_path(@token), params: { staff_report: { body: "確かめなしの送信" } }
    end
    assert_response :unprocessable_content
    assert_match "もう一度「送る」を押してください", response.body
    assert_select "textarea[name=?]", "staff_report[body]", text: "確かめなしの送信"

    token = css_select("input[name=authenticity_token]").first["value"]
    # ブラウザは同じサイトからの送信に Origin を付ける(no-referrer の画面だと null になり止まる)
    assert_no_difference -> { StaffReport.unscoped.count } do
      post shared_report_path(@token), params: { authenticity_token: token, staff_report: { body: "Origin が null" } },
        headers: { "Origin" => "null" }
    end
    assert_difference -> { StaffReport.unscoped.count }, 1 do
      post shared_report_path(@token), params: { authenticity_token: token, staff_report: { body: "画面から送った報告" } },
        headers: { "Origin" => "http://www.example.com" }
    end
    assert_redirected_to shared_report_path(@token)
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  test "送る画面は同じサイトにだけ参照元を渡し(送信の確かめのため)、時間割の画面はどこにも渡さない" do
    enable!
    get shared_report_path(@token)
    assert_select "meta[name=referrer][content=same-origin]"
    get shared_schedule_path(@token)
    assert_select "meta[name=referrer][content=no-referrer]"
  end

  # --- 見る(責任者・管理者) ---

  test "管理者は今の現場の報告を新しい順に見られ、名前が無ければ匿名と出る" do
    travel_to 2.hours.ago do
      report_in(sites(:one), body: "古い報告", reporter_name: "鈴木")
    end
    report_in(sites(:one), body: "新しい報告")

    sign_in_as users(:one)
    get staff_reports_path
    assert_response :success
    assert_select ".report-item", count: 2
    assert_select ".report-item:first-child .report-item-body", text: "新しい報告"
    assert_select ".report-item:first-child .report-item-name", text: "匿名"
    assert_select ".report-item:last-child .report-item-name", text: "鈴木"
  end

  test "現場の責任者も、担当の現場の報告を見られる" do
    report_in(sites(:one), body: "責任者が見る報告")
    sign_in_as users(:two)
    get staff_reports_path
    assert_response :success
    assert_match "責任者が見る報告", response.body
  end

  test "ログインしていないと一覧も切り替えも使えない" do
    report_in(sites(:one), body: "見せない報告")
    get staff_reports_path
    assert_redirected_to new_session_path

    patch acceptance_staff_reports_path, params: { enabled: 1 }
    assert_redirected_to new_session_path
    assert_not sites(:one).reload.staff_reports_enabled?
  end

  test "ほかの現場・ほかの会社の報告は見えず、印も削除もできない" do
    two = report_in(sites(:two), body: "現場2の報告")
    other = report_in(sites(:other), body: "別の会社の報告")

    # 責任者は担当でない現場に切り替えられない(今の現場は担当の現場から選ばれる)
    sign_in_as users(:two), site: sites(:two)
    get staff_reports_path
    assert_no_match "現場2の報告", response.body
    patch staff_report_path(two), params: { checked: 1 }
    assert_response :not_found
    delete staff_report_path(two)
    assert_response :not_found
    sign_out

    # 管理者でも、ほかの会社の報告は見えない
    sign_in_as users(:one), site: sites(:other)
    get staff_reports_path
    assert_no_match "別の会社の報告", response.body
    patch staff_report_path(other), params: { checked: 1 }
    assert_response :not_found
    delete staff_report_path(other)
    assert_response :not_found

    assert StaffReport.unscoped.exists?(two.id)
    assert StaffReport.unscoped.exists?(other.id)
    assert_nil other.reload.checked_at
  end

  test "確認したの印を付けて、外せる。未確認だけに絞れる" do
    report = report_in(sites(:one), body: "確認する報告")
    report_in(sites(:one), body: "まだ見ていない報告")
    sign_in_as users(:two)

    patch staff_report_path(report), params: { checked: 1 }
    assert_redirected_to staff_reports_path(anchor: "report-#{report.id}")
    report.reload
    assert report.checked_at.present?
    assert_equal "two@example.com", report.checked_by_email

    get staff_reports_path(filter: "unchecked")
    assert_select ".report-item", count: 1
    assert_match "まだ見ていない報告", response.body
    assert_match "未確認 1件", response.body

    patch staff_report_path(report), params: { checked: 0 }
    assert_nil report.reload.checked_at
    assert_nil report.checked_by_email
  end

  test "報告を削除できる(確認つき)" do
    report = report_in(sites(:one), body: "消す報告")
    sign_in_as users(:one)
    get staff_reports_path
    assert_select "form[action=?][data-turbo-confirm]", staff_report_path(report)

    assert_difference -> { StaffReport.unscoped.count }, -1 do
      delete staff_report_path(report)
    end
    assert_redirected_to staff_reports_path
  end

  test "責任者が受け付けのオン・オフを切り替えられる(今の現場だけ)" do
    sign_in_as users(:two)
    get staff_reports_path
    assert_match "受け付けていません", response.body
    assert_select "button.btn-primary", text: "受け付けを始める"

    patch acceptance_staff_reports_path, params: { enabled: 1 }
    assert sites(:one).reload.staff_reports_enabled?
    assert_not sites(:two).reload.staff_reports_enabled?

    report_in(sites(:one), body: "止めても残る報告")
    patch acceptance_staff_reports_path, params: { enabled: 0 }
    assert_not sites(:one).reload.staff_reports_enabled?
    get staff_reports_path
    assert_match "止めても残る報告", response.body
  end

  test "本文と名前の HTML はエスケープして出す" do
    report_in(sites(:one), body: "<script>alert(1)</script>", reporter_name: "<b>太郎</b>")
    sign_in_as users(:one)
    get staff_reports_path
    assert_no_match "<script>alert(1)</script>", response.body
    assert_no_match "<b>太郎</b>", response.body
    assert_includes response.body, "&lt;script&gt;alert(1)&lt;/script&gt;"
  end

  test "時間割の画面の共有リンクのカードに、未確認の数と一覧への入口を出す" do
    2.times { report_in(sites(:one)) }
    report_in(sites(:two))
    sign_in_as users(:one)
    get board_rotation_groups_path
    assert_select ".share-box-reports", text: /未確認 2件/
    assert_select ".share-box-reports a[href=?]", staff_reports_path
  end
end
