require "test_helper"

# rotepon.com・www.rotepon.com で開いた人を、同じページの app.rotepon.com へ移す
class RootDomainRedirectTest < ActionDispatch::IntegrationTest
  test "rotepon.com と www.rotepon.com は、同じページの app.rotepon.com へ移す" do
    %w[rotepon.com www.rotepon.com].each do |host|
      host! host
      get "/"
      assert_redirected_to "https://app.rotepon.com/", host
      assert_response :moved_permanently, host

      get "/signup?plan=corporate"
      assert_redirected_to "https://app.rotepon.com/signup?plan=corporate", host
    end
  end

  test "app.rotepon.com はそのまま開く" do
    host! "app.rotepon.com"
    get "/"
    assert_response :success
  end
end
