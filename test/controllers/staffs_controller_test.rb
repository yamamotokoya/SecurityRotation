require "test_helper"

class StaffsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  setup do
    @staff = staffs(:one)
  end

  # 名簿写真の AI 読み取りは既定で止めている。読み取りのテストでは一時的に有効にする
  teardown { ENV.delete("STAFF_PHOTO_IMPORT_ENABLED") }

  def enable_photo_import = ENV["STAFF_PHOTO_IMPORT_ENABLED"] = "1"

  test "名簿写真の読み取りは止めてあり、画面に出さず、送っても使えない" do
    get manage_staffs_url
    assert_select "form[action='#{photo_extract_staffs_path}']", count: 0
    assert_no_match "名簿の写真から取り込む", response.body

    post photo_extract_staffs_url, params: { image: fixture_file_upload("staff_roster_sample.jpg", "image/jpeg") }
    assert_redirected_to manage_staffs_url
    get photo_confirm_staffs_url
    assert_redirected_to manage_staffs_url
    post photo_save_staffs_url
    assert_redirected_to manage_staffs_url
  end

  test "should get index" do
    get staffs_url
    assert_response :success
    get manage_staffs_url
    assert_response :success
  end

  test "should get new" do
    get new_staff_url
    assert_response :success
  end

  test "should create staff" do
    assert_difference("Staff.count") do
      # employee_numberはユニーク制約があるため、既存フィクスチャと重複しない値を使う
      post staffs_url, params: { staff: { branch_name: @staff.branch_name, employee_number: "NewString", name: @staff.name, notes: @staff.notes, grade_override: @staff.grade_override, staff_type: @staff.staff_type } }
    end

    assert_redirected_to manage_staffs_url
    assert_equal "「#{@staff.name}」さんをスタッフに登録しました。", flash[:notice]
  end

  test "registering someone already in another site's roster adds them to this site instead of failing" do
    patch current_site_url, params: { site_id: sites(:two).id }

    assert_no_difference("Staff.count") do
      post staffs_url, params: { staff: { employee_number: @staff.employee_number, name: "My String", notes: "腰痛あり", grade_override: "A" } }
    end

    assert_redirected_to manage_staffs_url
    record = SiteStaff.find_by!(site: sites(:two), staff: @staff)
    assert_equal "腰痛あり", record.notes
    assert_equal "A", record.grade_override
    assert_equal "MyText", SiteStaff.find_by!(site: sites(:one), staff: @staff).notes, "ほかの現場の備考は変わらないこと"
  end

  test "registering a known employee number with a different name does not add anyone and offers the roster person" do
    patch current_site_url, params: { site_id: sites(:two).id }

    assert_no_difference([ "Staff.count", "SiteStaff.count" ]) do
      post staffs_url, params: { staff: { employee_number: @staff.employee_number, name: "別人太郎" } }
    end

    assert_response :unprocessable_content
    assert_includes response.body, "会社の名簿ではすでに「#{@staff.name}」さんです"
    assert_select "form[action=?]", join_staffs_path
  end

  test "registering someone already in this site says so" do
    assert_no_difference([ "Staff.count", "SiteStaff.count" ]) do
      post staffs_url, params: { staff: { employee_number: @staff.employee_number, name: @staff.name } }
    end

    assert_response :unprocessable_content
    assert_includes response.body, "この現場にすでに登録されています"
  end

  test "should show staff" do
    get staff_url(@staff)
    assert_response :success
  end

  test "should get edit" do
    get edit_staff_url(@staff)
    assert_response :success
  end

  test "should update staff" do
    patch staff_url(@staff), params: { staff: { branch_name: @staff.branch_name, employee_number: @staff.employee_number, name: @staff.name, notes: @staff.notes, grade_override: @staff.grade_override, staff_type: @staff.staff_type } }
    assert_redirected_to manage_staffs_url
    assert_equal "「#{@staff.name}」さんの情報を更新しました。", flash[:notice]
  end

  test "削除はこの現場から外すだけで、会社の名簿には残す" do
    assert_no_difference("Staff.count") do
      assert_difference("SiteStaff.count", -1) { delete staff_url(@staff) }
    end

    assert_redirected_to manage_staffs_url
    assert_not @staff.reload.in_current_site?
  end

  test "新しく登録した人は今の現場のスタッフになり、備考と評価はこの現場の記録に入る" do
    post staffs_url, params: { staff: { employee_number: "N1", name: "新人", staff_type: "アルバイト", notes: "腰痛あり", grade_override: "D" } }

    staff = Staff.find_by!(employee_number: "N1")
    record = staff.site_staffs.find_by!(site: sites(:one))
    assert_equal "腰痛あり", record.notes
    assert_equal "D", record.grade_override
  end

  test "評価は現場ごとに手で付け、「自動」に戻せる。ほかの現場の評価は変わらない" do
    patch staff_url(@staff), params: { staff: { name: @staff.name, grade_override: "D" } }
    assert_equal "D", SiteStaff.find_by!(site: sites(:one), staff: @staff).grade_override

    Current.set(site: sites(:two)) { @staff.join_current_site! }
    assert_nil SiteStaff.find_by!(site: sites(:two), staff: @staff).grade_override

    patch staff_url(@staff), params: { staff: { name: @staff.name, grade_override: "" } }
    assert_nil SiteStaff.find_by!(site: sites(:one), staff: @staff).grade_override, "自動に戻る"
  end

  test "S〜D 以外の評価は保存しない" do
    patch staff_url(@staff), params: { staff: { name: @staff.name, grade_override: "E" } }
    assert_response :unprocessable_content
    assert_nil SiteStaff.find_by!(site: sites(:one), staff: @staff).grade_override
  end

  test "スタッフの編集で、評価を自動か S〜D に決められ、今の評価と出勤日数が出る" do
    3.times { |n| @staff.work_histories.create!(work_date: Current.work_date - (n + 1)) }
    days = @staff.work_histories.where("work_date < ?", Current.work_date).distinct.count(:work_date)
    get edit_staff_url(@staff)

    assert_select "input[type=radio][name='staff[grade_override]']", 6
    assert_select "input[type=radio][name='staff[grade_override]'][value=''][checked]"
    assert_select "fieldset", text: /責任者だけが見られます（スタッフには見えません）/
    assert_select ".grade-summary .grade-badge", text: /\AC/
    assert_select ".grade-summary", text: /新人.*（自動）.*出勤 #{days}日/m
  end

  test "スタッフ一覧には、点数の代わりに評価の札と凡例を出し、久しぶりに来た人に札を付ける" do
    @staff.update!(grade_override: "D")
    @staff.work_histories.create!(work_date: Current.work_date - 120)
    WorkHistory.where(staff: @staff).where("work_date > ?", Current.work_date - 120).where("work_date < ?", Current.work_date).delete_all
    @staff.work_histories.find_or_create_by!(work_date: Current.work_date)
    get manage_staffs_url

    assert_response :success
    assert_select "td[data-label=評価] .grade-badge-d", 1
    assert_select ".grade-legend", text: /S\s*リーダーを任せられる.*D\s*要注意人物/m
    assert_no_match(/\d+点/, css_select("table.staff-table").text)

    # 出勤登録では、名前の横に小さく評価の札と「久しぶり」を出す
    get staffs_url
    assert_select "#staff_#{@staff.id} .grade-badge-d", 1
    assert_select "#staff_#{@staff.id} .return-badge", text: "久しぶり（120日ぶり）"
    assert_no_match(/\d+点/, response.body)
  end

  test "評価の目安を、この現場の設定として変えられる" do
    patch grade_settings_staffs_url, params: { site: { grade_b_days: 20, grade_a_days: 60, grade_drop_gap_days: 45 } }

    assert_redirected_to manage_staffs_url(anchor: "grade-settings")
    site = sites(:one).reload
    assert_equal [ 20, 60, 45 ], [ site.grade_b_days, site.grade_a_days, site.grade_drop_gap_days ]
    assert_equal [ 30, 90, 90 ], sites(:two).reload.then { |s| [ s.grade_b_days, s.grade_a_days, s.grade_drop_gap_days ] }, "ほかの現場は変わらない"
  end

  test "目安の日数を空欄で送ったときは、空欄のことだけを知らせる" do
    patch grade_settings_staffs_url, params: { site: { grade_b_days: "", grade_a_days: 90, grade_drop_gap_days: 90 } }

    assert_equal 1, flash[:alert].split("。").size, flash[:alert]
    assert_equal 30, sites(:one).reload.grade_b_days
  end

  test "1段下げる日数は7日より短くできない" do
    patch grade_settings_staffs_url, params: { site: { grade_b_days: 30, grade_a_days: 90, grade_drop_gap_days: 6 } }

    assert_match "7日から3650日の間で入れてください", flash[:alert]
    assert_equal 90, sites(:one).reload.grade_drop_gap_days
  end

  test "ほかの現場の人を加えるとき、評価が保存できなければ500にせず画面で知らせる" do
    patch current_site_url, params: { site_id: sites(:two).id }
    post staffs_url, params: { staff: { employee_number: @staff.employee_number, name: @staff.name, grade_override: "E" } }

    assert_response :unprocessable_content
    assert_includes response.body, "備考・評価は保存できませんでした"
  end

  test "「A」の日数が「B」より少ない目安は保存しない" do
    patch grade_settings_staffs_url, params: { site: { grade_b_days: 50, grade_a_days: 40, grade_drop_gap_days: 90 } }

    assert_match "「A」の日数", flash[:alert]
    assert_equal 30, sites(:one).reload.grade_b_days
  end

  test "会社の名簿から加えると両方の現場に出て、備考は現場ごとに別になる" do
    # 現場2で登録された人
    other = Current.set(site: sites(:two)) { Staff.create!(employee_number: "X1", name: "応援 太郎", notes: "現場2のメモ") }

    get roster_staffs_url
    assert_select "table.data-table tbody tr", text: /応援 太郎/

    post join_staffs_url, params: { staff_id: other.id }
    assert_redirected_to manage_staffs_url
    get manage_staffs_url
    assert_match "応援 太郎", response.body

    patch staff_url(other), params: { staff: { notes: "現場1のメモ" } }
    assert_equal "現場1のメモ", other.site_staffs.find_by!(site: sites(:one)).notes
    assert_equal "現場2のメモ", other.site_staffs.find_by!(site: sites(:two)).notes
  end

  test "同じ日にほかの現場でも出勤していると、出勤にしたときに知らせる" do
    @staff.site_staffs.create!(site: sites(:two))
    WorkHistory.create!(staff: @staff, site: sites(:two), work_date: Date.current)

    post toggle_attendance_staff_url(@staff)
    assert_match "現場2", flash[:alert]
  end

  test "photo_extract requires an image" do
    enable_photo_import
    post photo_extract_staffs_url
    assert_redirected_to manage_staffs_url
    assert_equal "名簿の写真を選んでください。", flash[:alert]
  end

  test "photo_extract redirects to the confirmation screen, which shows the extracted rows" do
    enable_photo_import
    extracted_rows = [ { "employee_number" => "9001", "name" => "テスト太郎", "branch_name" => "テスト支社" } ]
    fake_extractor = Object.new
    fake_extractor.define_singleton_method(:call) { extracted_rows }

    # `.new`側をProcで差し替える(戻り値自体に#callを生やすとstubの「callableなら
    # 実行する」判定に引っかかってしまうため、生成をラップするlambdaを渡す)
    StaffPhotoExtractor.stub :new, ->(_image) { fake_extractor } do
      post photo_extract_staffs_url, params: { image: fixture_file_upload("staff_roster_sample.jpg", "image/jpeg") }
    end

    # Turbo Driveはフォーム送信(POST)後に直接renderすると画面が更新されないため、
    # 必ずGETの確認画面へリダイレクトする実装になっている
    assert_redirected_to photo_confirm_staffs_url

    follow_redirect!
    assert_response :success
    assert_select "input[name=?][value=?]", "rows[0][employee_number]", "9001"
  end

  test "photo_extract redirects with an alert for an unsupported image" do
    enable_photo_import
    StaffPhotoExtractor.stub :new, ->(_image) { raise StaffPhotoExtractor::UnsupportedImageError } do
      post photo_extract_staffs_url, params: { image: fixture_file_upload("staff_roster_sample.jpg", "image/jpeg") }
    end

    assert_redirected_to manage_staffs_url
    assert_match(/対応していない画像形式/, flash[:alert])
  end

  test "photo_confirm flags rows that match an existing staff vs brand-new ones" do
    enable_photo_import
    extracted_rows = [
      { "employee_number" => staffs(:one).employee_number, "name" => "誤読チェック太郎", "branch_name" => nil },
      { "employee_number" => "brand-new-9999", "name" => "新規花子", "branch_name" => nil }
    ]
    fake_extractor = Object.new
    fake_extractor.define_singleton_method(:call) { extracted_rows }

    StaffPhotoExtractor.stub :new, ->(_image) { fake_extractor } do
      post photo_extract_staffs_url, params: { image: fixture_file_upload("staff_roster_sample.jpg", "image/jpeg") }
    end
    follow_redirect!

    assert_match(/更新: #{Regexp.escape(staffs(:one).name)}/, response.body)
    assert_match(/新しく登録/, response.body)
    # 写真の確認画面には、貼り付け用の「列の割り当て」を出さない
    assert_select "select[name='columns[]']", 0
    assert_no_match "列の割り当て", response.body
  end

  test "photo_confirm redirects back with an alert when there is nothing to review" do
    enable_photo_import
    get photo_confirm_staffs_url
    assert_redirected_to manage_staffs_url
    assert_match(/読み取り結果が見つかりませんでした/, flash[:alert])
  end

  test "photo_save saves checked rows and marks today's attendance" do
    enable_photo_import
    assert_difference("Staff.count", 1) do
      post photo_save_staffs_url, params: {
        rows: { "0" => { include: "1", employee_number: "9002", name: "写真太郎", branch_name: "写真支社" } }
      }
    end

    staff = Staff.find_by(employee_number: "9002")
    assert_equal "写真太郎", staff.name
    assert staff.work_histories.exists?(work_date: Date.current)
    assert_redirected_to manage_staffs_url
  end

  test "photo_save skips unchecked rows" do
    enable_photo_import
    assert_no_difference("Staff.count") do
      post photo_save_staffs_url, params: {
        rows: { "0" => { include: "0", employee_number: "9003", name: "除外太郎", branch_name: "除外支社" } }
      }
    end
  end

  # ===== エクセルからの貼り付け =====

  test "スタッフの画面に、エクセルから貼り付ける欄がある(Turbo を使わずに送る)" do
    get manage_staffs_url
    assert_select "form[action='#{paste_confirm_staffs_path}'][data-turbo='false'] textarea[name='roster_text']"
  end

  test "貼り付けると確認画面が出て、同じ名前の人がいる行は既定でチェックを外す" do
    Staff.create!(name: "既存 花子", organization: organizations(:one))
    post paste_confirm_staffs_url, params: { roster_text: "山田 太郎\n既存　花子\n山田太郎\n" }

    assert_response :success
    assert_select "h1", "貼り付けた名簿を確かめる"
    assert_select "form[action='#{paste_save_staffs_path}']"
    assert_select "input[name='rows[0][name]'][value='山田 太郎']"
    assert_select "input[name='rows[0][include]'][checked]"
    assert_select "input[name='rows[1][include]']:not([checked])"
    assert_select "input[name='rows[2][include]']:not([checked])"
    assert_match "名簿に同じ名前の人がいます", response.body
    assert_match "上の行と同じ名前です", response.body
    assert_select "input[type=checkbox][name='attend'][checked]"
  end

  test "ほかの会社に同じ名前の人がいても、同じ名前とはみなさない" do
    Current.set(site: sites(:other)) { Staff.create!(name: "他社 一郎", organization: organizations(:other)) }
    post paste_confirm_staffs_url, params: { roster_text: "他社 一郎" }

    assert_select "input[name='rows[0][include]'][checked]"
    assert_no_match "名簿に同じ名前の人がいます", response.body
  end

  test "社員番号が名簿にあり名前も同じ行は「更新」と出す" do
    post paste_confirm_staffs_url, params: { roster_text: "MyString1\tMy String" }
    assert_match "更新: MyString", response.body
    assert_select "input[name='rows[0][employee_number]'][value='MyString1']"
    assert_select "input[name='rows[0][include]'][checked]"
  end

  test "社員番号で見つかる人の名前が違う行は、別の人の上書きを防ぐためチェックを外して知らせる" do
    post paste_confirm_staffs_url, params: { roster_text: "社員番号\t氏名\nMyString1\t新しい 名前" }
    assert_match "社員番号が同じ別の人（MyString）がいます。番号の列が違うかもしれません", response.body
    assert_select "input[name='rows[0][include]']:not([checked])"
  end

  test "名前が無い行・同じ社員番号が2回目の行・長すぎる名前の行は、チェックを外して知らせる" do
    long = "長" * 51
    post paste_confirm_staffs_url, params: { roster_text: "社員番号\t氏名\nA-1\t\nB-1\t一人目\nB-1\t二人目\nC-1\t#{long}" }
    assert_match "名前がありません", response.body
    assert_match "上の行と同じ社員番号です", response.body
    assert_match "長すぎます", response.body
    assert_select "input[name='rows[0][include]']:not([checked])"
    assert_select "input[name='rows[1][include]'][checked]"
    assert_select "input[name='rows[2][include]']:not([checked])"
    assert_select "input[name='rows[3][include]']:not([checked])"
  end

  test "貼り付けた文字が長すぎるときは、お知らせを出して戻す" do
    post paste_confirm_staffs_url, params: { roster_text: "あ" * 70_000 }
    assert_redirected_to manage_staffs_url
    assert_match "長すぎます。何回かに分けて貼り付けて", flash[:alert]
  end

  test "名前の無い人は、社員番号があっても新しくは作らない。既存の人の更新なら名前はそのまま" do
    assert_no_difference("Staff.count") do
      post paste_save_staffs_url, params: { rows: {
        "0" => { include: "1", employee_number: "NEW-1", name: "" },
        "1" => { include: "1", employee_number: "MyString1", name: "", branch_name: "名古屋支社" }
      } }
    end
    assert_equal "MyString", @staff.reload.name
    assert_equal "名古屋支社", @staff.branch_name
  end

  test "長すぎる名前は登録しない" do
    assert_no_difference("Staff.count") do
      post paste_save_staffs_url, params: { rows: { "0" => { include: "1", employee_number: "", name: "長" * 51 } } }
    end
    assert_match "登録できませんでした", flash[:alert]
  end

  test "写真の保存では、ふりがなを渡さない" do
    enable_photo_import
    post photo_save_staffs_url, params: {
      rows: { "0" => { include: "1", employee_number: "9010", name: "写真 一郎", name_kana: "しゃしん いちろう" } }
    }
    assert_nil Staff.find_by(employee_number: "9010").name_kana
  end

  test "空の貼り付けは、お知らせを出して戻す" do
    post paste_confirm_staffs_url, params: { roster_text: " \n " }
    assert_redirected_to manage_staffs_url
    assert_match "名前を読み取れませんでした", flash[:alert]
  end

  test "多すぎる貼り付けは、お知らせを出して戻す" do
    post paste_confirm_staffs_url, params: { roster_text: (1..501).map { |i| "人#{i}" }.join("\n") }
    assert_redirected_to manage_staffs_url
    assert_match "500人まで", flash[:alert]
  end

  test "登録すると、社員番号が無い人も新しく登録し、この現場に入れて出勤にする" do
    assert_difference("Staff.count", 2) do
      post paste_save_staffs_url, params: {
        attend: "1",
        rows: {
          "0" => { include: "1", employee_number: "", name: "貼付 太郎", branch_name: "東京支社" },
          "1" => { include: "1", employee_number: "P-1", name: "貼付 次郎", branch_name: "" },
          "2" => { include: "0", employee_number: "", name: "外した 人", branch_name: "" }
        }
      }
    end
    assert_redirected_to manage_staffs_url
    assert_match "2人をスタッフに登録しました", flash[:notice]

    taro = Staff.find_by(name: "貼付 太郎")
    assert_nil taro.employee_number
    assert_equal "東京支社", taro.branch_name
    assert taro.sites.include?(sites(:one))
    assert taro.work_histories.exists?(work_date: Date.current, site: sites(:one))
    assert Staff.find_by(employee_number: "P-1").work_histories.exists?(work_date: Date.current)
  end

  test "「出勤にもする」を外すと、名簿と現場に入れるだけで出勤にはしない" do
    post paste_save_staffs_url, params: {
      attend: "0",
      rows: { "0" => { include: "1", employee_number: "", name: "休み 太郎" } }
    }
    staff = Staff.find_by(name: "休み 太郎")
    assert staff.sites.include?(sites(:one))
    assert_not staff.work_histories.exists?
    assert_match "出勤にはしていません", flash[:notice]
  end

  test "同じ名前の人がいても、チェックを付ければ別の人として新しく登録する" do
    Staff.create!(name: "同名 花子", organization: organizations(:one))
    assert_difference("Staff.count", 1) do
      post paste_save_staffs_url, params: { rows: { "0" => { include: "1", employee_number: "", name: "同名 花子" } } }
    end
    assert_equal 2, Staff.where(name: "同名 花子").count
  end

  test "社員番号が名簿にある行は、新しく作らずに更新する" do
    assert_no_difference("Staff.count") do
      post paste_save_staffs_url, params: { rows: { "0" => { include: "1", employee_number: "MyString1", name: "更新 太郎", branch_name: "大阪支社" } } }
    end
    assert_equal "更新 太郎", @staff.reload.name
    assert_equal "大阪支社", @staff.branch_name
  end

  test "ほかの会社に同じ社員番号の人がいても、その人は変えずに自分の会社に登録する" do
    other = Current.set(site: sites(:other)) { Staff.create!(name: "他社 一郎", employee_number: "X-1", organization: organizations(:other)) }
    assert_difference -> { Staff.unscoped.where(organization: organizations(:one)).count }, 1 do
      post paste_save_staffs_url, params: { rows: { "0" => { include: "1", employee_number: "X-1", name: "自社 一郎" } } }
    end
    assert_equal "他社 一郎", Staff.unscoped.find(other.id).name
  end

  # ===== 列の割り当て(会社ごとに形の違う名簿) =====

  test "貼り付けの確認画面に列の割り当てを出し、貼った文字を隠し欄で持つ" do
    post paste_confirm_staffs_url, params: { roster_text: "山田\t太郎\tA警備\n佐藤\t花子\tB警備" }
    assert_select "form[action='#{paste_confirm_staffs_path}'][data-turbo='false']" do
      assert_select "input[type=hidden][name='roster_text']" do |inputs|
        assert_equal "山田\t太郎\tA警備\n佐藤\t花子\tB警備", inputs.first["value"]
      end
      assert_select "select[name='columns[]']", 3
      assert_select "select#paste_column_0 option[selected][value='last_name']"
      assert_select "select#paste_column_1 option[selected][value='first_name']"
      assert_select "select#paste_column_2 option[selected][value='branch_name']"
      assert_select "input[type=checkbox][name='header']:not([checked])"
    end
    assert_select "input[name='rows[0][name]'][value='山田 太郎']"
    assert_select "input[name='rows[0][branch_name]'][value='A警備']"
  end

  test "割り当てを直して読み直すと、その割り当てで一覧を作り直し、登録できる" do
    text = "ID\t姓\t名\t電話\n5001\t割当\t太郎\t090-1111-2222\n5002\t割当\t次郎\t090-3333-4444"
    post paste_confirm_staffs_url, params: { roster_text: text, header: "1", columns: %w[employee_number last_name first_name skip] }
    assert_response :success
    assert_select "input[name='rows[0][employee_number]'][value='5001']"
    assert_select "input[name='rows[0][name]'][value='割当 太郎']"
    assert_select "input[name='rows[1][name]'][value='割当 次郎']"
    assert_select "input[name='rows[2][name]']", 0
    assert_select "input[type=checkbox][name='header'][checked]"
    assert_select "select#paste_column_3 option[selected][value='skip']"

    assert_difference("Staff.count", 2) do
      post paste_save_staffs_url, params: { rows: {
        "0" => { include: "1", employee_number: "5001", name: "割当 太郎" },
        "1" => { include: "1", employee_number: "5002", name: "割当 次郎" }
      } }
    end
    assert_equal "割当 太郎", Staff.find_by(employee_number: "5001").name
  end

  test "同じ役を2つの列に選ぶと知らせる。名前の列が無ければ知らせ、どの行もチェックしない" do
    post paste_confirm_staffs_url, params: { roster_text: "1001\t2002\t山田 太郎", header: "0", columns: %w[employee_number employee_number name] }
    assert_match "「社員番号」が2つの列で選ばれています", response.body

    post paste_confirm_staffs_url, params: { roster_text: "1001\t山田 太郎", header: "0", columns: %w[employee_number skip] }
    assert_response :success
    assert_match "名前の列を選んでください", response.body
    assert_select "input[name='rows[0][include]']:not([checked])"
    assert_match "名前がありません", response.body
  end

  test "どの列も使わないにすると、登録ボタンを出さずに割り当ての画面のままにする" do
    post paste_confirm_staffs_url, params: { roster_text: "山田 太郎\tA警備", header: "0", columns: %w[skip skip] }
    assert_response :success
    assert_match "読み取れた人がいません", response.body
    assert_select "form[action='#{paste_save_staffs_path}']", 0
  end

  test "割り当てを直したあとの行にも、同名・社員番号が同じ別人・重複・長すぎるの守りが効く" do
    Staff.create!(name: "既存 花子", organization: organizations(:one))
    long = "長" * 26
    text = "既存\t花子\t\nMy\tSan\tMyString1\n新しい\t人\tMyString1\n別\t人\t\n別\t人\t\n#{long}\t#{long}\t"
    post paste_confirm_staffs_url, params: { roster_text: text, header: "0", columns: %w[last_name first_name employee_number] }
    assert_match "名簿に同じ名前の人がいます", response.body
    assert_match "上の行と同じ社員番号です", response.body
    assert_match "上の行と同じ名前です", response.body
    assert_match "長すぎます", response.body
    assert_select "input[name='rows[0][include]']:not([checked])"
    assert_select "input[name='rows[1][include]']:not([checked])" # 「My San」は社員番号 MyString1 の人(MyString)と別の名前
    assert_match "社員番号が同じ別の人（MyString）がいます", response.body
    assert_select "input[name='rows[2][include]']:not([checked])"
    assert_select "input[name='rows[3][include]'][checked]"
    assert_select "input[name='rows[4][include]']:not([checked])"
    assert_select "input[name='rows[5][include]']:not([checked])"
  end

  test "割り当てを直して読み直しても、長さ・行数の上限は同じ" do
    post paste_confirm_staffs_url, params: { roster_text: "あ" * 70_000, header: "0", columns: %w[name] }
    assert_redirected_to manage_staffs_url
    post paste_confirm_staffs_url, params: { roster_text: (1..501).map { |i| "人#{i}" }.join("\n"), header: "0", columns: %w[name] }
    assert_redirected_to manage_staffs_url
    assert_match "500人まで", flash[:alert]
  end

  test "割り当てを直して読み直しても、ほかの会社の人は同じ名前・同じ社員番号とみなさない" do
    Current.set(site: sites(:other)) { Staff.create!(name: "他社 一郎", employee_number: "X-1", organization: organizations(:other)) }
    post paste_confirm_staffs_url, params: { roster_text: "X-1\t他社\t一郎", header: "0", columns: %w[employee_number last_name first_name] }
    assert_select "input[name='rows[0][include]'][checked]"
    assert_no_match "同じ名前の人がいます", response.body
    assert_no_match "社員番号が同じ別の人（", response.body
  end

  test "名前が見出しの言葉の行は、見出しの行のようだと知らせてチェックを外す" do
    post paste_confirm_staffs_url, params: { roster_text: "従業員No\t氏名\n1001\t山田 太郎", header: "0", columns: %w[employee_number name] }
    assert_match "見出しの行のようです", response.body
    assert_select "input[name='rows[0][include]']:not([checked])"
    assert_select "input[name='rows[1][include]'][checked]"
  end

  test "読み取れた人が0人のときは、登録を案内する文を出さない" do
    post paste_confirm_staffs_url, params: { roster_text: "山田 太郎", header: "0", columns: %w[skip] }
    assert_no_match "人分を読み込みました", response.body
    assert_no_match "まだ登録していません", response.body
  end

  # ===== 区分(社員・アルバイト・派遣など自由に書ける) =====

  test "区分の列は行ごとの入力欄にそのまま入り、20文字を超える行はチェックを外して知らせる" do
    Staff.create!(name: "候補 用", staff_type: "契約", organization: organizations(:one))
    Current.set(site: sites(:other)) { Staff.create!(name: "他社 区分", staff_type: "他社だけの区分", organization: organizations(:other)) }
    post paste_confirm_staffs_url, params: { roster_text: "氏名\t雇用形態\n区分 一\t正社員\n区分 二\t派遣\n区分 三\t#{"長" * 21}" }
    assert_select "input[name='rows[0][staff_type]'][value='正社員'][list='staff-type-options']"
    assert_select "input[name='rows[1][staff_type]'][value='派遣']"
    assert_select "input[name='rows[1][include]'][checked]"
    assert_select "input[name='rows[2][include]']:not([checked])"
    assert_match "区分が長すぎます（20文字まで）", response.body
    # 候補は社員・アルバイトと、この会社の区分だけ
    assert_select "datalist#staff-type-options option[value='社員']"
    assert_select "datalist#staff-type-options option[value='契約']"
    assert_select "datalist#staff-type-options option[value='他社だけの区分']", 0
    # 区分の列があるときは「区分の列が無い人は」を出さない
    assert_select "input[type=text][name='default_staff_type']", 0
  end

  test "区分の列が無いときは「区分の列が無い人は」を出し、既定はアルバイト" do
    post paste_confirm_staffs_url, params: { roster_text: "区分 なし" }
    assert_select "input[type=text][name='default_staff_type'][value='アルバイト']"
    assert_select "input[name='rows[0][staff_type]'][value='']"
  end

  test "登録: 新しい人は行の区分、空なら「区分の列が無い人は」、それも空ならアルバイト。既にいる人は区分が空でないときだけ変える" do
    @staff.update!(staff_type: "アルバイト")
    other = Staff.create!(name: "既存 区分", employee_number: "K-1", staff_type: "社員", organization: organizations(:one))
    post paste_save_staffs_url, params: {
      default_staff_type: " 派遣 ",
      rows: {
        "0" => { include: "1", employee_number: "", name: "区分 契約", staff_type: "契約社員" },
        "1" => { include: "1", employee_number: "", name: "区分 空欄", staff_type: "" },
        "2" => { include: "1", employee_number: "MyString1", name: "MyString", staff_type: "社員" },
        "3" => { include: "1", employee_number: "K-1", name: "既存 区分", staff_type: " " }
      }
    }
    assert_equal "契約社員", Staff.find_by(name: "区分 契約").staff_type
    assert_equal "派遣", Staff.find_by(name: "区分 空欄").staff_type
    assert_equal "社員", @staff.reload.staff_type
    assert_equal "社員", other.reload.staff_type

    post paste_save_staffs_url, params: { default_staff_type: "", rows: { "0" => { include: "1", employee_number: "", name: "区分 既定" } } }
    assert_equal "アルバイト", Staff.find_by(name: "区分 既定").staff_type
  end

  test "登録: 区分が20文字を超えると登録しない" do
    assert_no_difference("Staff.count") do
      post paste_save_staffs_url, params: { rows: { "0" => { include: "1", employee_number: "", name: "区分 長い", staff_type: "長" * 21 } } }
    end
    assert_match "登録できませんでした", flash[:alert]
  end

  test "手動の登録フォームの区分は自由入力で、候補を出す。前後の空白はそろえる" do
    get new_staff_url
    assert_select "input[type=text][name='staff[staff_type]'][list='staff-type-options']"
    assert_select "datalist#staff-type-options option[value='アルバイト']"
    post staffs_url, params: { staff: { name: "手動 区分", staff_type: "　派遣 " } }
    assert_equal "派遣", Staff.find_by(name: "手動 区分").staff_type
  end

  test "貼り付けの中で同じ名前が2回出たら、社員番号が違っても2回目のチェックを外す" do
    post paste_confirm_staffs_url, params: { roster_text: "従業員ID\tスタッフ名\nS-301\t浜田 一樹\nS-305\t浜田　一樹" }
    assert_select "input[name='rows[0][include]'][checked]"
    assert_select "input[name='rows[1][include]']:not([checked])"
    assert_match "上の行と同じ名前です", response.body
  end

  test "既にいる人を更新する行は、変わる項目(区分・所属先・氏名)を出す。空の欄・同じ値は出さない" do
    @staff.update!(staff_type: "アルバイト", branch_name: "東京支社")
    text = "社員番号\t氏名\t所属先\t区分\nMyString1\tMyString\t大阪支社\t派遣"
    post paste_confirm_staffs_url, params: { roster_text: text }
    assert_select ".roster-confirm-changes li", text: "区分: アルバイト → 派遣"
    assert_select ".roster-confirm-changes li", text: "所属先: 東京支社 → 大阪支社"
    assert_select ".roster-confirm-changes li", 2

    post paste_confirm_staffs_url, params: { roster_text: "社員番号\t氏名\t所属先\nMyString1\tMyString\t東京支社" }
    assert_match "更新: MyString", response.body
    assert_select ".roster-confirm-changes", 0
  end

  test "確認画面の区分・氏名・所属先の欄には長さの上限がある" do
    post paste_confirm_staffs_url, params: { roster_text: "区分 なし" }
    assert_select "input[name='rows[0][staff_type]'][maxlength='20']"
    assert_select "input[name='rows[0][name]'][maxlength='50']"
    assert_select "input[name='rows[0][branch_name]'][maxlength='50']"
    assert_select "input[name='default_staff_type'][maxlength='20']"
  end

  test "登録できない行があっても、その行だけ飛ばしてほかの人は登録し、理由を知らせる" do
    assert_difference("Staff.count", 1) do
      post paste_save_staffs_url, params: { rows: {
        "0" => { include: "1", employee_number: "", name: "飛ばす 人", staff_type: "長" * 21 },
        "1" => { include: "1", employee_number: "", name: "残る 人", staff_type: "派遣" }
      } }
    end
    assert Staff.exists?(name: "残る 人")
    assert_not Staff.exists?(name: "飛ばす 人")
    assert_match "1人をスタッフに登録しました", flash[:notice]
    assert_match "1人は登録できませんでした（飛ばす 人: 区分は20文字以内で入力してください）", flash[:alert]
  end

  test "同じ名前の印には、別の人ならチェックを付ければ登録できると添える" do
    Staff.create!(name: "既存 花子", organization: organizations(:one))
    post paste_confirm_staffs_url, params: { roster_text: "既存 花子\n山田 太郎\n山田 太郎" }
    assert_match "名簿に同じ名前の人がいます。別の人なら、チェックを付ければ新しく登録します", response.body
    assert_match "上の行と同じ名前です。別の人なら、チェックを付ければ登録します", response.body
  end

  test "区分の候補は20文字以下の値だけ" do
    Staff.create!(name: "候補 短い", staff_type: "契約", organization: organizations(:one))
    Staff.new(name: "候補 長い", staff_type: "長" * 21, organization: organizations(:one)).save!(validate: false)
    get new_staff_url
    assert_select "datalist#staff-type-options option[value='契約']"
    assert_select "datalist#staff-type-options option[value='#{"長" * 21}']", 0
  end

  # ===== 名簿の CSV(貼り付けと同じ確認画面を通す) =====

  def roster_csv(content, name = "roster.csv") = Rack::Test::UploadedFile.new(StringIO.new(content), "text/csv", original_filename: name)

  test "スタッフの画面の CSV の取り込みは、Turbo を使わずに送る" do
    get manage_staffs_url
    assert_select "form[action='#{import_staffs_path}'][data-turbo='false'] input[type=file][name='file']"
  end

  test "見出しが違う CSV(Shift_JIS)でも、すぐ登録せず列の割り当てつきの確認画面を出す" do
    csv = "従業員ID,スタッフ名,雇用形態,携帯\r\nK-1,取込 一郎,派遣,090-1111-2222\r\n".encode("CP932").b
    assert_no_difference("Staff.count") { post import_staffs_url, params: { file: roster_csv(csv) } }
    assert_response :success
    assert_select "h1", "取り込んだ名簿を確かめる"
    assert_select "select#paste_column_0 option[selected][value='employee_number']"
    assert_select "select#paste_column_1 option[selected][value='name']"
    assert_select "select#paste_column_2 option[selected][value='staff_type']"
    assert_select "select#paste_column_3 option[selected][value='skip']"
    assert_select "input[name='rows[0][name]'][value='取込 一郎']"
    assert_select "input[name='rows[0][staff_type]'][value='派遣']"
    # 読み直しも CSV の確認画面のまま
    assert_select "form[action='#{paste_confirm_staffs_path}'] input[type=hidden][name='source'][value='csv']"
    assert_select "form[action='#{paste_save_staffs_path}']"
  end

  test "CSV の確認画面で割り当てを直して読み直し、登録できる(社員番号なしの行も)" do
    text = "姓\t名前\t会社\n取込\t二郎\tA警備"
    post paste_confirm_staffs_url, params: { source: "csv", roster_text: text, header: "1", columns: %w[last_name first_name branch_name] }
    assert_select "h1", "取り込んだ名簿を確かめる"
    assert_select "input[name='rows[0][name]'][value='取込 二郎']"
    assert_difference("Staff.count", 1) do
      post paste_save_staffs_url, params: { attend: "1", rows: { "0" => { include: "1", employee_number: "", name: "取込 二郎", branch_name: "A警備" } } }
    end
    assert Staff.find_by(name: "取込 二郎").work_histories.exists?(work_date: Date.current)
  end

  test "CSV: BOM 付き UTF-8 のセル内カンマ・改行も1人分として読む" do
    post import_staffs_url, params: { file: roster_csv(%(\uFEFF氏名,所属先\n"取込 三郎","東京,本社\n2階"\n)) }
    assert_select "input[name='rows[0][name]'][value='取込 三郎']"
    assert_select "input[name='rows[0][branch_name]'][value='東京,本社 2階']"
    assert_select "input[name='rows[1][name]']", 0
  end

  test "CSV: エクセルのファイル・空・大きすぎる・多すぎるときは、お知らせを出して戻す" do
    post import_staffs_url, params: { file: roster_csv("PK", "名簿.xlsx") }
    assert_redirected_to manage_staffs_url
    assert_match "CSV UTF-8（コンマ区切り）", flash[:alert]

    post import_staffs_url, params: { file: roster_csv("") }
    assert_match "名前を読み取れませんでした", flash[:alert]

    post import_staffs_url, params: { file: roster_csv("あ" * 70_000) }
    assert_match "大きすぎます（200KBまで）", flash[:alert]

    post import_staffs_url, params: { file: roster_csv((1..501).map { |i| "人#{i}" }.join("\n")) }
    assert_match "500人までです。何回かに分けて取り込んでください", flash[:alert]

    post import_staffs_url
    assert_match "CSVファイルを選んでください", flash[:alert]
  end

  test "CSV: Shift_JIS で 200KB 以下なら、UTF-8 で膨らんでも読む。読み直しでも同じ上限" do
    names = (1..450).map { |i| "取込 #{"髙" * 195}#{i}" }
    csv = ("氏名\r\n" + names.join("\r\n")).encode("CP932").b
    assert_operator csv.bytesize, :<=, StaffPasteParser::MAX_BYTES
    assert_operator csv.force_encoding("CP932").encode("UTF-8").bytesize, :>, StaffPasteParser::MAX_BYTES
    post import_staffs_url, params: { file: roster_csv(csv.b) }
    assert_response :success
    text = css_select("input[type=hidden][name='roster_text']").first["value"]
    post paste_confirm_staffs_url, params: { source: "csv", roster_text: text, header: "1", columns: %w[name] }
    assert_response :success
    assert_select "input[name='rows[449][name]']"
  end

  test "CSV: 名簿の上の題名の行は読まず、確認画面で知らせる" do
    post import_staffs_url, params: { file: roster_csv("派遣スタッフ名簿,,\n,,\n社員番号,氏名,所属先\nT-1,題名 一郎,A警備\n") }
    assert_match "上の1行は題名とみなして読みませんでした", response.body
    assert_select "input[name='rows[0][name]'][value='題名 一郎']"
  end

  test "CSV: 名前を読めなかったときは、名前の列があるかを確かめるよう知らせる" do
    post import_staffs_url, params: { file: roster_csv(",,\n") }
    assert_match "名前の列があるか、中身が空でないか確かめてください", flash[:alert]
  end

  test "チェックした行が無ければ、お知らせを出す" do
    assert_no_difference("Staff.count") do
      post paste_save_staffs_url, params: { rows: { "0" => { include: "0", employee_number: "", name: "外した 人" } } }
    end
    assert_match "登録する人がいませんでした", flash[:alert]
  end

  test "写真の確認画面も同じ画面で出し、写真の文言のまま" do
    enable_photo_import
    get manage_staffs_url # セッションを作る
    rows = [ { "employee_number" => "MyString1", "name" => "MyString", "branch_name" => "" } ]
    StaffPhotoExtractor.stub(:new, ->(_) { Struct.new(:call).new(rows) }) do
      post photo_extract_staffs_url, params: { image: fixture_file_upload("staff_roster_sample.jpg", "image/jpeg") }
    end
    get photo_confirm_staffs_url
    assert_select "h1", "写真から読み取った内容を確かめる"
    assert_select "form[action='#{photo_save_staffs_path}']"
  end
end
