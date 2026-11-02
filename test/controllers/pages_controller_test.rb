require "test_helper"

class PagesControllerTest < ActionDispatch::IntegrationTest
  test "利用規約などはログインしなくても見られる" do
    %w[/terms /privacy /tokushoho].each do |path|
      get path
      assert_response :success, path
    end
  end
end
