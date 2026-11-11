require "test_helper"

class PagesControllerTest < ActionDispatch::IntegrationTest
  test "利用規約などはログインしなくても見られる" do
    %w[/terms /privacy /tokushoho].each do |path|
      get path
      assert_response :success, path
    end
  end

  test "問い合わせ先は運営のアドレスで、個人の Gmail を出さない" do
    [ root_url, privacy_url, tokushoho_url ].each do |url|
      get url
      assert_select "a[href=?]", "mailto:support@rotepon.com", { minimum: 1 }, url
      assert_no_match(/gmail\.com/, response.body, url)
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
