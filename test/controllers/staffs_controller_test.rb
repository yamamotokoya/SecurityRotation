require "test_helper"

class StaffsControllerTest < ActionDispatch::IntegrationTest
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
      post staffs_url, params: { staff: { branch_name: @staff.branch_name, employee_number: @staff.employee_number, name: @staff.name, notes: @staff.notes, score_adjustment: @staff.score_adjustment, staff_type: @staff.staff_type } }
    end

    assert_redirected_to staff_url(Staff.last)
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

  test "should destroy staff" do
    assert_difference("Staff.count", -1) do
      delete staff_url(@staff)
    end

    assert_redirected_to staffs_url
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
    assert staff.work_histories.exists?(work_date: Date.today)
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
