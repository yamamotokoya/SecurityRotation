require "test_helper"

class RotationsControllerTest < ActionDispatch::IntegrationTest
  test "should get show" do
    get rotations_show_url
    assert_response :success
  end

  test "should get create" do
    get rotations_create_url
    assert_response :success
  end
end
