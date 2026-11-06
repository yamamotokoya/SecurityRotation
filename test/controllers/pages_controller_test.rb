require "test_helper"

class PagesControllerTest < ActionDispatch::IntegrationTest
  test "利用規約などはログインしなくても見られる" do
    %w[/terms /privacy /tokushoho].each do |path|
      get path
      assert_response :success, path
    end
  end

  test "利用規約などに、埋め忘れの【 】や下書きの注意が残っていない" do
    %w[/terms /privacy /tokushoho].each do |path|
      get path
      assert_not_includes response.body, "【", path
      assert_not_includes response.body, "下書き", path
    end
  end
end
