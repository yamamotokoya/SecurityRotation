require "test_helper"

class StaffsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  setup do
    @staff = staffs(:one)
  end

  test "should get index" do
    get staffs_url
    assert_response :success
  end

  test "should get new" do
    get new_staff_url
    assert_response :success
  end

  test "should create staff" do
    assert_difference("Staff.count") do
      # employee_numberはユニーク制約があるため、既存フィクスチャと重複しない値を使う
      post staffs_url, params: { staff: { branch_name: @staff.branch_name, employee_number: "NewString", name: @staff.name, notes: @staff.notes, score_adjustment: @staff.score_adjustment, staff_type: @staff.staff_type } }
    end

    assert_redirected_to staff_url(Staff.last)
  end

  test "registering someone already in another site's roster adds them to this site instead of failing" do
    patch current_site_url, params: { site_id: sites(:two).id }

    assert_no_difference("Staff.count") do
      post staffs_url, params: { staff: { employee_number: @staff.employee_number, name: "My String", notes: "腰痛あり", score_adjustment: "2" } }
    end

    assert_redirected_to staffs_url
    record = SiteStaff.find_by!(site: sites(:two), staff: @staff)
    assert_equal "腰痛あり", record.notes
    assert_equal 2, record.score_adjustment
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
    patch staff_url(@staff), params: { staff: { branch_name: @staff.branch_name, employee_number: @staff.employee_number, name: @staff.name, notes: @staff.notes, score_adjustment: @staff.score_adjustment, staff_type: @staff.staff_type } }
    assert_redirected_to staff_url(@staff)
  end

  test "削除はこの現場から外すだけで、会社の名簿には残す" do
    assert_no_difference("Staff.count") do
      assert_difference("SiteStaff.count", -1) { delete staff_url(@staff) }
    end

    assert_redirected_to staffs_url
    assert_not @staff.reload.in_current_site?
  end

  test "新しく登録した人は今の現場のスタッフになり、備考とスコア補正はこの現場の記録に入る" do
    post staffs_url, params: { staff: { employee_number: "N1", name: "新人", staff_type: "アルバイト", notes: "腰痛あり", score_adjustment: 2 } }

    staff = Staff.find_by!(employee_number: "N1")
    record = staff.site_staffs.find_by!(site: sites(:one))
    assert_equal "腰痛あり", record.notes
    assert_equal 2, record.score_adjustment
  end

  test "会社の名簿から加えると両方の現場に出て、備考は現場ごとに別になる" do
    # 現場2で登録された人
    other = Current.set(site: sites(:two)) { Staff.create!(employee_number: "X1", name: "応援 太郎", notes: "現場2のメモ") }

    get roster_staffs_url
    assert_select "table.data-table tbody tr", text: /応援 太郎/

    post join_staffs_url, params: { staff_id: other.id }
    assert_redirected_to staffs_url
    get staffs_url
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
    post photo_extract_staffs_url
    assert_redirected_to staffs_url
    assert_equal "⚠️ 名簿の写真を選択してください。", flash[:alert]
  end

  test "photo_extract redirects to the confirmation screen, which shows the extracted rows" do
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
    StaffPhotoExtractor.stub :new, ->(_image) { raise StaffPhotoExtractor::UnsupportedImageError } do
      post photo_extract_staffs_url, params: { image: fixture_file_upload("staff_roster_sample.jpg", "image/jpeg") }
    end

    assert_redirected_to staffs_url
    assert_match(/対応していない画像形式/, flash[:alert])
  end

  test "photo_confirm flags rows that match an existing staff vs brand-new ones" do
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

    assert_match(/🔄 更新: #{Regexp.escape(staffs(:one).name)}/, response.body)
    assert_match(/🆕 新規登録/, response.body)
  end

  test "photo_confirm redirects back with an alert when there is nothing to review" do
    get photo_confirm_staffs_url
    assert_redirected_to staffs_url
    assert_match(/読み取り結果が見つかりませんでした/, flash[:alert])
  end

  test "photo_save saves checked rows and marks today's attendance" do
    assert_difference("Staff.count", 1) do
      post photo_save_staffs_url, params: {
        rows: { "0" => { include: "1", employee_number: "9002", name: "写真太郎", branch_name: "写真支社" } }
      }
    end

    staff = Staff.find_by(employee_number: "9002")
    assert_equal "写真太郎", staff.name
    assert staff.work_histories.exists?(work_date: Date.current)
    assert_redirected_to staffs_url
  end

  test "photo_save skips unchecked rows" do
    assert_no_difference("Staff.count") do
      post photo_save_staffs_url, params: {
        rows: { "0" => { include: "0", employee_number: "9003", name: "除外太郎", branch_name: "除外支社" } }
      }
    end
  end
end
