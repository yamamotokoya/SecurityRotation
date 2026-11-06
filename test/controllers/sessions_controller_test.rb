require "test_helper"

class SessionsControllerTest < ActionDispatch::IntegrationTest
  setup { @user = User.take }

  test "new" do
    get new_session_path
    assert_response :success
  end

  test "create with valid credentials" do
    post session_path, params: { email_address: @user.email_address, password: "password" }

    assert_redirected_to root_path
    assert cookies[:session_id]
  end

  test "create with invalid credentials" do
    post session_path, params: { email_address: @user.email_address, password: "wrong" }

    assert_redirected_to new_session_path
    assert_nil cookies[:session_id]
  end

  test "destroy" do
    sign_in_as(User.take)

    delete session_path

    assert_redirected_to new_session_path
    assert_empty cookies[:session_id]
  end

  test "未ログインでは管理画面に入れずログイン画面へ戻される" do
    get rotation_path
    assert_redirected_to new_session_path

    get board_rotation_groups_path
    assert_redirected_to new_session_path
  end

  test "個人の申し込みを閉じていても、ログイン画面に法人プランの申し込みが出る" do
    Rails.env.stub(:production?, true) do
      get new_session_url
      assert_select "a[href=?]", apply_path(type: "corporate")
      assert_select "a[href=?]", signup_path, count: 0
    end
  end
end
