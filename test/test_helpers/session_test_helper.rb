module SessionTestHelper
  # site を渡すと、ログイン後にその現場へ切り替える(省略時は現場1)
  def sign_in_as(user, site: sites(:one))
    Current.session = user.sessions.create!

    ActionDispatch::TestRequest.create.cookie_jar.tap do |cookie_jar|
      cookie_jar.signed[:session_id] = Current.session.id
      cookies["session_id"] = cookie_jar[:session_id]
    end
    patch current_site_path, params: { site_id: site.id } if site
    Current.site = site
  end

  def sign_out
    Current.session&.destroy!
    cookies.delete("session_id")
  end
end

ActiveSupport.on_load(:action_dispatch_integration_test) do
  include SessionTestHelper
end
