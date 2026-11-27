require "test_helper"

# トラブル報告(法人プラン・complimentary だけ): 会社の管理者と現場の責任者が、現場で起きたことを
# 同じページで見る。くわしい仕様は TroubleReport の先頭
class TroubleReportsTest < ActionDispatch::IntegrationTest
  include ActionCable::TestHelper
  include ActiveJob::TestHelper

  setup do
    @org = organizations(:one) # complimentary
    @admin = users(:one)
    @manager = users(:two) # 現場1の責任者
  end

  def photo(name = "trouble_photo_with_gps.jpg", type = "image/jpeg")
    fixture_file_upload(name, type)
  end

  def report_in(site, author: @admin, **attrs)
    report = TroubleReport.new(site:, category: "trouble", occurred_at: 1.hour.ago, body: "東門で口論", **attrs)
    report.write_author(author)
    report.save!
    report
  end

  def send_report(**attrs)
    post trouble_reports_path, params: {
      trouble_report: { category: "accident", occurred_at: Time.current.strftime("%Y-%m-%dT%H:%M"), body: "来場者が転倒" }.merge(attrs)
    }
  end

  def other_org_user
    @other_org_user ||= User.create!(email_address: "other-admin@example.com", password: "password",
                                     organization: organizations(:other), role: "admin")
  end

  def manager_of(site)
    user = User.create!(email_address: "manager-#{site.id}@example.com", password: "password", organization: site.organization, role: "manager")
    SiteMembership.create!(user:, site:)
    user
  end

  # --- プラン ---

  test "法人プランと complimentary では、「記録」のタブに出て開ける(帯には「記録」だけ)" do
    %w[complimentary corporate].each do |plan|
      @org.update!(plan:)
      sign_in_as @admin
      get trouble_reports_path
      assert_response :success, plan
      assert_select "a.nav-link[href=?]", trouble_reports_path, 0
      assert_select "a.nav-link.nav-link-active[href=?]", records_path, text: "記録"
      assert_select ".record-tabs a.record-tab.is-current[href=?]", trouble_reports_path, text: /トラブル報告/
      assert_select "h1", "トラブル報告"
      assert_select "a.btn-primary[href=?]", new_trouble_report_path
      sign_out
    end
  end

  test "個人プランでは、記録のタブを押すと法人プランの案内だけが出て、サーバー側でも止まる" do
    report = report_in(sites(:one))
    @org.update!(plan: "personal", trial_ends_at: 1.day.ago, subscription_status: "active") # お試しのあとは、支払っていても使えない
    photo_id = Current.set(site: sites(:one)) { report.photos.attach(io: StringIO.new("x"), filename: "a.jpg", content_type: "image/jpeg"); report.photos_attachments.first.id }
    sign_in_as @admin

    get trouble_reports_path
    assert_response :success
    assert_select ".record-tabs a.record-tab.is-current[href=?]", trouble_reports_path
    # 法人の機能が使えない会社には、未確認の数を出さない(中身を見せない)
    assert_select ".record-tabs a[href=?] .record-tab-count", trouble_reports_path, 0
    assert_match "トラブル報告は法人プランで使えます。", response.body
    assert_select ".trouble-plan-guide a[href=?]", apply_path(type: "corporate")
    assert_select ".trouble-list", count: 0
    assert_select ".btn-primary", count: 0
    assert_no_match "東門で口論", response.body

    get new_trouble_report_path
    assert_redirected_to trouble_reports_path
    get trouble_report_path(report)
    assert_redirected_to trouble_reports_path
    assert_no_difference -> { TroubleReport.count } do
      send_report
    end
    assert_redirected_to trouble_reports_path
    assert_no_difference -> { TroubleReportComment.count } do
      post trouble_report_comments_path(report), params: { trouble_report_comment: { body: "了解" } }
    end
    patch trouble_report_path(report), params: { checked: 1 }
    assert_nil report.reload.checked_at
    get trouble_report_photo_path(report, photo_id)
    assert_response :not_found
  end

  test "個人プランでは、スタッフからの報告に「トラブル報告に上げる」を出さない" do
    Current.set(site: sites(:one)) { StaffReport.create!(body: "手すりがぐらつく") }
    sign_in_as @admin
    get staff_reports_path
    assert_select "a", text: "トラブル報告に上げる", count: 1

    @org.update!(plan: "personal", trial_ends_at: 1.day.ago, subscription_status: "active")
    get staff_reports_path
    assert_select "a", text: "トラブル報告に上げる", count: 0
  end

  # --- 書く ---

  test "現場の責任者が今の現場の分を書ける。書いた人と立場が残る" do
    sign_in_as @manager
    get new_trouble_report_path
    assert_response :success
    assert_select "input[type=radio][name=?]", "trouble_report[category]", count: 5
    %w[トラブル 事故 傷病者 迷子捜索 その他].each { |label| assert_select ".trouble-category-choice", text: label }
    assert_select "select[name=?] option", "trouble_report[post_id]", text: "FixturePostOne"
    assert_select "textarea[name=?][maxlength=?]", "trouble_report[body]", TroubleReport::BODY_MAX.to_s
    assert_select "input[type=file][name=?][multiple][accept=?]", "trouble_report[photos][]", "image/*"
    assert_select "input[type=submit][value=?].btn-primary", "送る"
    assert_select ".btn-primary", count: 1
    # 起きた日時は、初めは今
    assert_select "input[name=?][value=?]", "trouble_report[occurred_at]", Time.current.strftime("%Y-%m-%dT%H:%M")

    assert_difference -> { TroubleReport.count }, 1 do
      send_report(category: "injury", post_id: posts(:one).id, location_text: " 券売機の前 ")
    end
    report = TroubleReport.last
    assert_redirected_to trouble_report_path(report)
    assert_equal sites(:one), report.site
    assert_equal "injury", report.category
    assert_equal "FixturePostOne 券売機の前", report.location
    assert_equal "来場者が転倒", report.body
    assert_equal @manager, report.user
    assert_equal "two@example.com", report.author_email
    assert_equal "manager", report.author_role
    follow_redirect!
    assert_match "トラブル報告を送りました。", response.body
    assert_select ".trouble-tag-injury", "傷病者"
    assert_match "two@example.com（現場の責任者）", response.body
  end

  test "区分・中身・先の日時・長すぎる中身は、日本語で戻される" do
    sign_in_as @admin
    assert_no_difference -> { TroubleReport.count } do
      send_report(category: "", body: "")
    end
    assert_response :unprocessable_entity
    assert_match "区分を選んでください", response.body
    assert_match "中身を書いてください", response.body

    send_report(occurred_at: 2.hours.from_now.strftime("%Y-%m-%dT%H:%M"))
    assert_response :unprocessable_entity
    assert_match "起きた日時は今より前の日時にしてください", response.body

    send_report(body: "あ" * (TroubleReport::BODY_MAX + 1))
    assert_response :unprocessable_entity
    assert_match "中身は#{TroubleReport::BODY_MAX}字までにしてください", response.body

    send_report(category: "fire")
    assert_response :unprocessable_entity
    assert_match "区分を選んでください", response.body
  end

  test "ほかの現場の配置場所は場所に使わない" do
    other_post = Current.set(site: sites(:two)) { Post.create!(name: "現場2の門", required_count: 1, rotation_type: "single_post") }
    sign_in_as @admin
    send_report(post_id: other_post.id)
    assert_nil TroubleReport.last.location
  end

  # --- 写真 ---

  test "写真は位置情報を消してから保存し、元の写真は残さない" do
    original = file_fixture("trouble_photo_with_gps.jpg").binread
    assert_includes original, "Exif\x00\x00".b

    sign_in_as @admin
    send_report(photos: [ photo, photo("trouble_photo_with_gps.png", "image/png") ])
    report = TroubleReport.last
    assert_equal 2, report.photos.count
    assert_equal 2, ActiveStorage::Blob.count
    report.photos.each do |attached|
      data = attached.download
      assert_not_includes data, "Exif\x00\x00".b
      assert_not_includes data, "GPS"
      assert attached.blob.metadata["location_removed"]
    end
    assert_not_equal original, report.photos.first.download
  end

  test "写真は4枚まで・1枚10MBまで・写真の形式だけ" do
    sign_in_as @admin
    assert_no_difference -> { TroubleReport.count } do
      send_report(photos: Array.new(TroubleReport::PHOTO_MAX + 1) { photo })
    end
    assert_response :unprocessable_entity
    assert_match "写真は#{TroubleReport::PHOTO_MAX}枚までにしてください", response.body
    assert_match "写真を付けていた場合は、もう一度選んでください。", response.body

    big = Tempfile.new([ "big", ".jpg" ])
    big.binmode
    big.write(file_fixture("trouble_photo_with_gps.jpg").binread)
    big.write("\x00" * (TroublePhoto::MAX_BYTES + 1))
    big.flush
    assert_no_difference -> { TroubleReport.count } do
      send_report(photos: [ Rack::Test::UploadedFile.new(big.path, "image/jpeg") ])
    end
    assert_match "写真は1枚10MBまでにしてください", response.body

    fake = Tempfile.new([ "fake", ".jpg" ])
    fake.write("<script>alert(1)</script>")
    fake.flush
    assert_no_difference -> { TroubleReport.count + ActiveStorage::Blob.count } do
      send_report(photos: [ Rack::Test::UploadedFile.new(fake.path, "image/jpeg") ])
    end
    assert_match "写真（JPEG・PNG・HEIC）を選んでください。", response.body

    assert_difference -> { TroubleReport.count }, 1 do
      send_report(photos: Array.new(TroubleReport::PHOTO_MAX) { photo })
    end
    assert_equal TroubleReport::PHOTO_MAX, TroubleReport.last.photos.count
  ensure
    big&.close!
    fake&.close!
  end

  test "写真は、見られる人にだけ権限を確かめてから返す(署名つきの URL は作らない)" do
    sign_in_as @admin
    send_report(photos: [ photo ])
    report = TroubleReport.last
    attachment = report.photos_attachments.first

    get trouble_report_path(report)
    assert_select "img[src=?]", trouble_report_photo_path(report, attachment)
    assert_no_match "/rails/active_storage", response.body
    assert_not Rails.application.routes.url_helpers.respond_to?(:rails_blob_path)

    get trouble_report_photo_path(report, attachment)
    assert_response :success
    assert_equal "image/jpeg", response.media_type
    assert_match "private", response.headers["Cache-Control"]
    assert_equal attachment.download, response.body

    # 現場1の責任者も見られる
    sign_out
    sign_in_as @manager
    get trouble_report_photo_path(report, attachment)
    assert_response :success

    # ログインしていない人
    sign_out
    get trouble_report_photo_path(report, attachment)
    assert_redirected_to new_session_path

    # ほかの会社の人
    sign_in_as other_org_user, site: sites(:other)
    get trouble_report_photo_path(report, attachment)
    assert_response :not_found
    sign_out

    # 同じ会社でも、現場2だけの責任者
    sign_in_as manager_of(sites(:two)), site: sites(:two)
    get trouble_report_photo_path(report, attachment)
    assert_response :not_found
    sign_out

    # ほかの報告の写真の ID をつなげても返さない
    sign_in_as @admin
    other = report_in(sites(:one))
    get trouble_report_photo_path(other, attachment)
    assert_response :not_found
  end

  # --- 見る範囲 ---

  test "管理者は全部の現場の分を、責任者は自分の現場の分を見る。ほかの会社の分は見えない" do
    mine = report_in(sites(:one), body: "現場1のこと")
    second = report_in(sites(:two), body: "現場2のこと")
    foreign = report_in(sites(:other), author: other_org_user, body: "別の会社のこと")

    sign_in_as @admin
    get trouble_reports_path
    assert_match "現場1のこと", response.body
    assert_match "現場2のこと", response.body
    assert_no_match "別の会社のこと", response.body
    get trouble_report_path(second)
    assert_response :success
    get trouble_report_path(foreign)
    assert_response :not_found
    sign_out

    sign_in_as @manager
    get trouble_reports_path
    assert_match "現場1のこと", response.body
    assert_no_match "現場2のこと", response.body
    assert_no_match "別の会社のこと", response.body
    get trouble_report_path(mine)
    assert_response :success
    get trouble_report_path(second)
    assert_response :not_found
    post trouble_report_comments_path(second), params: { trouble_report_comment: { body: "のぞき見" } }
    assert_response :not_found
    sign_out

    sign_in_as other_org_user, site: sites(:other)
    get trouble_reports_path
    assert_match "別の会社のこと", response.body
    assert_no_match "現場1のこと", response.body
    get trouble_report_path(mine)
    assert_response :not_found
  end

  test "一覧は書いた順で、新しいものが上。現場と未確認で絞り込める" do
    old = report_in(sites(:one), body: "先に書いた")
    old.update_columns(created_at: 2.hours.ago)
    report_in(sites(:two), body: "あとで書いた", occurred_at: 3.hours.ago)

    sign_in_as @admin
    get trouble_reports_path
    assert_operator response.body.index("あとで書いた"), :<, response.body.index("先に書いた")
    assert_select ".trouble-entry-site", text: "現場2"

    get trouble_reports_path(site_id: sites(:two).id)
    assert_match "あとで書いた", response.body
    assert_no_match "先に書いた", response.body

    old.check!(@admin)
    get trouble_reports_path(filter: "unchecked")
    assert_match "あとで書いた", response.body
    assert_no_match "先に書いた", response.body

    # ほかの会社の現場を指定しても、ほかの会社の分は出ない
    report_in(sites(:other), author: other_org_user, body: "別の会社のこと")
    get trouble_reports_path(site_id: sites(:other).id)
    assert_no_match "別の会社のこと", response.body
  end

  test "中身・場所・コメントの文字はそのまま文字として出す(XSS)" do
    report = report_in(sites(:one), body: "<script>alert('x')</script>\n2行目", location: "<img src=x onerror=alert(1)>")
    report.comments.create!(body: "<b>太字</b>", author_email: "<i>a</i>@example.com", author_role: "admin")

    sign_in_as @manager
    get trouble_reports_path
    assert_no_match "<script>alert", response.body
    assert_no_match "<img src=x", response.body
    get trouble_report_path(report)
    assert_no_match "<script>alert", response.body
    assert_no_match "<img src=x", response.body
    assert_no_match "<b>太字</b>", response.body
    assert_no_match "<i>a</i>", response.body
    assert_match "&lt;script&gt;", response.body
    assert_match "&lt;b&gt;太字&lt;/b&gt;", response.body
  end

  # --- コメント ---

  test "会社側・現場側のどちらもコメントを書け、書いた人と日時が出る。消せるのは書いた本人だけ" do
    report = report_in(sites(:one))

    sign_in_as @manager
    post trouble_report_comments_path(report), params: { trouble_report_comment: { body: "救護室に引き継ぎました" } }
    assert_redirected_to trouble_report_path(report, anchor: "comments")
    sign_out

    sign_in_as @admin
    post trouble_report_comments_path(report), params: { trouble_report_comment: { body: "取引先に連絡済み" } }
    get trouble_report_path(report)
    assert_select ".trouble-comment", 2
    assert_select ".trouble-comment-who", "two@example.com"
    assert_select ".trouble-comment-role", "現場の責任者"
    assert_select ".trouble-comment-role", "管理者"
    assert_select ".trouble-comment-time", minimum: 2
    assert_select "h2", /コメント 2件/
    # 入れ子の返信は無い
    assert_select ".trouble-comment .trouble-comment", count: 0

    managers_comment = report.comments.find_by(author_email: "two@example.com")
    assert_select "#comment-#{managers_comment.id} form", count: 0
    assert_no_difference -> { TroubleReportComment.count } do
      delete trouble_report_comment_path(report, managers_comment)
    end
    mine = report.comments.find_by(author_email: "one@example.com")
    assert_difference -> { TroubleReportComment.count }, -1 do
      delete trouble_report_comment_path(report, mine)
    end
  end

  test "コメントは空・500字を超えると日本語で戻される" do
    report = report_in(sites(:one))
    sign_in_as @admin
    post trouble_report_comments_path(report), params: { trouble_report_comment: { body: " " } }
    assert_response :unprocessable_entity
    assert_match "コメントを書いてください", response.body
    post trouble_report_comments_path(report), params: { trouble_report_comment: { body: "あ" * 501 } }
    assert_match "コメントは500字までにしてください", response.body
  end

  test "ユーザーを消しても、書いた人のメールと立場は文字で残り、画面は崩れない" do
    user = manager_of(sites(:one))
    report = report_in(sites(:one), author: user, body: "消える人の報告")
    comment = report.comments.new(body: "消える人のコメント")
    comment.write_author(user)
    comment.save!
    user.destroy!

    assert_nil report.reload.user_id
    assert_nil comment.reload.user_id
    sign_in_as @admin
    get trouble_report_path(report)
    assert_response :success
    assert_match "manager-#{sites(:one).id}@example.com（現場の責任者）", response.body
    assert_select ".trouble-comment-who", "manager-#{sites(:one).id}@example.com"
  end

  # --- 確認の印 ---

  test "会社の管理者が「確認しました」を押せ、誰がいつ確認したかが現場にも見える" do
    report = report_in(sites(:one), author: @manager)

    sign_in_as @manager
    get trouble_report_path(report)
    assert_select "button", text: "確認しました", count: 0
    patch trouble_report_path(report), params: { checked: 1 }
    assert_nil report.reload.checked_at
    sign_out

    sign_in_as @admin
    get trouble_report_path(report)
    assert_select "button", text: "確認しました"
    patch trouble_report_path(report), params: { checked: 1 }
    assert_redirected_to trouble_report_path(report)
    assert report.reload.checked?
    assert_equal "one@example.com", report.checked_by_email
    sign_out

    sign_in_as @manager
    get trouble_report_path(report)
    assert_select ".trouble-checked", /確認済み.*one@example\.com/
    get trouble_reports_path
    assert_select ".trouble-checked", /確認済み/
    sign_out

    # 外せる(押し間違いを戻す)
    sign_in_as @admin
    patch trouble_report_path(report), params: { checked: 0 }
    assert_nil report.reload.checked_at
    assert_nil report.checked_by_email
  end

  test "削除は会社の管理者だけ。写真のファイルとコメントも消える" do
    sign_in_as @manager
    send_report(photos: [ photo ])
    report = TroubleReport.last
    report.comments.create!(body: "メモ", author_email: "two@example.com", author_role: "manager")
    delete trouble_report_path(report)
    assert TroubleReport.exists?(report.id)
    sign_out

    sign_in_as @admin
    blob = report.photos.first.blob
    assert blob.service.exist?(blob.key)
    perform_enqueued_jobs do
      delete trouble_report_path(report)
    end
    assert_redirected_to trouble_reports_path
    assert_not TroubleReport.exists?(report.id)
    assert_equal 0, TroubleReportComment.where(trouble_report_id: report.id).count
    assert_equal 0, ActiveStorage::Attachment.count
    assert_not ActiveStorage::Blob.exists?(blob.id)
    assert_not blob.service.exist?(blob.key)
  end

  # --- スタッフからの報告から上げる ---

  test "スタッフからの報告を、名前を入れずにトラブル報告に上げられ、元の報告とつながる" do
    staff_report = Current.set(site: sites(:one)) { StaffReport.create!(body: "西口の段差でつまずいた人がいた", reporter_name: "山本") }
    sign_in_as @manager
    get staff_reports_path
    assert_select "a[href=?]", new_trouble_report_path(staff_report_id: staff_report.id), text: "トラブル報告に上げる"

    get new_trouble_report_path(staff_report_id: staff_report.id)
    assert_select "textarea[name=?]", "trouble_report[body]", text: "西口の段差でつまずいた人がいた"
    assert_no_match "山本", response.body
    assert_match "スタッフの名前は入っていません。", response.body
    assert_select "input[type=hidden][name=?][value=?]", "trouble_report[staff_report_id]", staff_report.id.to_s

    send_report(body: "西口の段差でつまずいた人がいた", staff_report_id: staff_report.id)
    report = TroubleReport.last
    assert_equal staff_report, report.staff_report
    get trouble_report_path(report)
    assert_match "スタッフからの報告から上げました。", response.body

    get staff_reports_path
    assert_select "a[href=?]", trouble_report_path(report), text: "トラブル報告に上げました"

    # 元の報告を消しても、トラブル報告は残る(つなぎだけ外れる)
    delete staff_report_path(staff_report)
    assert_nil report.reload.staff_report_id
  end

  test "ほかの現場のスタッフからの報告は上げられない" do
    other = Current.set(site: sites(:two)) { StaffReport.create!(body: "現場2の報告") }
    sign_in_as @manager
    get new_trouble_report_path(staff_report_id: other.id)
    assert_no_match "現場2の報告", response.body
    send_report(staff_report_id: other.id)
    assert_nil TroubleReport.last.staff_report_id
  end

  # --- リアルタイム ---

  test "開いている画面は、権限を確かめる配り先を、会社と現場で分けて受け取る" do
    report = report_in(sites(:one))
    sign_in_as @admin
    get trouble_reports_path
    assert_select "turbo-cable-stream-source[channel=?]", "TroubleReportsChannel", 1
    assert_select "meta[name=turbo-refresh-method][content=morph]"
    org_name = Turbo::StreamsChannel.verified_stream_name(css_select("turbo-cable-stream-source").first["signed-stream-name"])
    assert_equal "trouble:#{@org.to_gid_param}", org_name

    get trouble_report_path(report)
    site_name = Turbo::StreamsChannel.verified_stream_name(css_select("turbo-cable-stream-source").first["signed-stream-name"])
    assert_equal "trouble:#{sites(:one).to_gid_param}", site_name
    sign_out

    # 責任者の一覧は、担当の現場の分だけ(会社の分は受け取らない)
    sign_in_as @manager
    get trouble_reports_path
    names = css_select("turbo-cable-stream-source").map { |el| Turbo::StreamsChannel.verified_stream_name(el["signed-stream-name"]) }
    assert_equal [ "trouble:#{sites(:one).to_gid_param}" ], names
  end

  test "書く・コメント・確認の印で、その現場と会社の配り先にだけ合図が届き、ほかの会社には届かない" do
    site_stream = "trouble:#{sites(:one).to_gid_param}"
    org_stream = "trouble:#{@org.to_gid_param}"
    other_site_stream = "trouble:#{sites(:two).to_gid_param}"
    foreign_org_stream = "trouble:#{organizations(:other).to_gid_param}"
    foreign_site_stream = "trouble:#{sites(:other).to_gid_param}"

    sign_in_as @manager
    assert_broadcasts(site_stream, 1) { assert_broadcasts(org_stream, 1) { send_report } }
    report = TroubleReport.last
    assert_broadcasts(site_stream, 1) do
      post trouble_report_comments_path(report), params: { trouble_report_comment: { body: "追記" } }
    end
    sign_out

    sign_in_as @admin
    assert_broadcasts(org_stream, 1) { patch trouble_report_path(report), params: { checked: 1 } }

    [ other_site_stream, foreign_org_stream, foreign_site_stream ].each do |stream|
      assert_no_broadcasts(stream)
    end
    # 配るのは「新しくして」の合図だけで、中身は入れない
    broadcasts(site_stream).each do |message|
      html = message.is_a?(String) ? JSON.parse(message) : message
      assert_match 'action="refresh"', html.to_s
      assert_no_match "来場者が転倒", html.to_s
      assert_no_match "追記", html.to_s
    end
  end

  # --- 消えるとき ---

  test "現場を消すと、トラブル報告・コメント・写真(ファイルも)が一緒に消える" do
    sign_in_as @admin, site: sites(:two)
    send_report(photos: [ photo ])
    report = TroubleReport.last
    assert_equal sites(:two), report.site
    report.comments.create!(body: "メモ", author_email: "one@example.com", author_role: "admin")
    blob = report.photos.first.blob
    kept = report_in(sites(:one), body: "残る報告")

    perform_enqueued_jobs do
      sites(:two).destroy_with_data!
    end
    assert_not TroubleReport.exists?(report.id)
    assert_equal 0, TroubleReportComment.where(trouble_report_id: report.id).count
    assert_not ActiveStorage::Blob.exists?(blob.id)
    assert_not blob.service.exist?(blob.key)
    assert TroubleReport.exists?(kept.id)
  end

  # --- レビューで直したところ ---

  test "書く画面を開いたときの現場に保存する(別のタブで現場を切り替えても取り違えない)" do
    sign_in_as @admin # 今の現場は現場1
    get new_trouble_report_path
    assert_select "input[type=hidden][name=?][value=?]", "trouble_report[site_id]", sites(:one).id.to_s
    # 別のタブで現場2に切り替えた
    patch current_site_path, params: { site_id: sites(:two).id }
    send_report(site_id: sites(:one).id, post_id: posts(:one).id)
    report = TroubleReport.last
    assert_equal sites(:one), report.site
    assert_equal "FixturePostOne", report.location
  end

  test "使えない現場の id を送っても保存しない" do
    sign_in_as @manager # 現場1だけの責任者
    [ sites(:two), sites(:other) ].each do |site|
      assert_no_difference -> { TroubleReport.count } do
        send_report(site_id: site.id)
      end
      assert_redirected_to new_trouble_report_path
    end
  end

  test "場所は、配置場所の名前が長くても全体が上限を超えないよう切り詰める。自由に書く欄は100字まで" do
    long_post = Current.set(site: sites(:one)) { Post.create!(name: "長" * 180, required_count: 1, rotation_type: "single_post") }
    sign_in_as @admin
    send_report(post_id: long_post.id, location_text: "あ" * TroubleReport::LOCATION_TEXT_MAX)
    report = TroubleReport.last
    assert_equal TroubleReport::LOCATION_MAX, report.location.length
    assert report.location.end_with?(" " + "あ" * TroubleReport::LOCATION_TEXT_MAX)

    assert_no_difference -> { TroubleReport.count } do
      send_report(location_text: "あ" * (TroubleReport::LOCATION_TEXT_MAX + 1))
    end
    assert_response :unprocessable_entity
    assert_match "場所（自由に書く欄）は#{TroubleReport::LOCATION_TEXT_MAX}字までにしてください", response.body
  end

  test "コメントの本文に配列を送っても500にならない" do
    report = report_in(sites(:one))
    sign_in_as @admin
    assert_no_difference -> { TroubleReportComment.count } do
      post trouble_report_comments_path(report), params: { trouble_report_comment: { body: [ "a", "b" ] } }
    end
    assert_response :unprocessable_entity
  end

  test "コメントが戻されたときはエラーの文が出て、欄は書きかけを残す箱の中にある" do
    report = report_in(sites(:one))
    sign_in_as @admin
    post trouble_report_comments_path(report), params: { trouble_report_comment: { body: "あ" * 501 } }
    assert_response :unprocessable_entity
    # エラーの文は、書きかけを残す箱(data-turbo-permanent)の外にある
    assert_select "#trouble-comment-form .alert-danger", /コメントは500字までにしてください/
    assert_select "[data-turbo-permanent] .alert-danger", count: 0
    assert_select "#trouble-comment-body-field[data-turbo-permanent] textarea[name=?]", "trouble_report_comment[body]"
    assert_select "form#trouble-comment-form[data-turbo-permanent]", count: 0
  end

  test "削除されたトラブル報告を開くと、削除された旨と一覧への道を出す" do
    report = report_in(sites(:one))
    sign_in_as @manager
    report.destroy!
    get trouble_report_path(report)
    assert_response :not_found
    assert_match "このトラブル報告は削除されました。", response.body
    assert_select "a[href=?]", trouble_reports_path, text: "トラブル報告の一覧へ"
  end

  test "写真のファイルが無いときは、日本語の画面で404にする" do
    sign_in_as @admin
    send_report(photos: [ photo ])
    report = TroubleReport.last
    attachment = report.photos_attachments.first
    attachment.blob.service.delete(attachment.blob.key)
    get trouble_report_photo_path(report, attachment)
    assert_response :not_found
    assert_match "写真が見つかりません。", response.body
    assert_no_match "max-age=3600", response.headers["Cache-Control"].to_s
  end

  test "本番で libvips が読めないときは、写真を受け付けず日本語で断る" do
    TroublePhoto.vips = false
    TroublePhoto.fallback_allowed = false
    sign_in_as @admin
    assert_no_difference -> { TroubleReport.count + ActiveStorage::Blob.count } do
      send_report(photos: [ photo ])
    end
    assert_response :unprocessable_entity
    assert_match "いまは写真を保存できません。写真を外して送ってください。", response.body
    # 写真が無ければ書ける
    assert_difference -> { TroubleReport.count }, 1 do
      send_report
    end
  ensure
    TroublePhoto.vips = nil
    TroublePhoto.fallback_allowed = nil
  end

  test "法人から個人に戻った会社でも、管理者は削除だけはできる(中身は見せない)" do
    report = report_in(sites(:one), body: "中身は見せない")
    sign_in_as @admin
    send_report(photos: [ photo ])
    with_photo = TroubleReport.last
    blob = with_photo.photos.first.blob
    @org.update!(plan: "personal", trial_ends_at: 1.day.ago)

    get trouble_reports_path
    assert_match "トラブル報告は法人プランで使えます。", response.body
    assert_match "法人プラン・お試し中に書いたトラブル報告 2件", response.body
    assert_no_match "中身は見せない", response.body
    assert_no_match "来場者が転倒", response.body
    assert_select ".trouble-leftover-list button", text: "削除", count: 2
    get trouble_report_path(report)
    assert_redirected_to trouble_reports_path

    perform_enqueued_jobs do
      delete trouble_report_path(with_photo)
    end
    assert_redirected_to trouble_reports_path
    assert_not TroubleReport.exists?(with_photo.id)
    assert_not blob.service.exist?(blob.key)
    sign_out

    # 現場の責任者は削除できない・一覧も出ない
    sign_in_as @manager
    get trouble_reports_path
    assert_select ".trouble-leftover-list", count: 0
    delete trouble_report_path(report)
    assert TroubleReport.exists?(report.id)
  end
end
