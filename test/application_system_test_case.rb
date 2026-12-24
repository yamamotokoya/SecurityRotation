require "test_helper"

require "capybara/selenium/driver"

# Chrome 158 から、テストの合間の後片付け(Capybara が全部の場所のクッキーを消す命令 origin: "*")が
# 「* は URL ではない」と断られ、ブラウザのテストが全部落ちるようになった(2026-12)。
# Capybara の main ではもう直っている(3.40.0 の次の版。まだ出ていない)ので、同じ直し方をここに写す。
# Capybara の新しい版が出て Gemfile.lock を上げたら、このモジュールごと消す
module ChromeResetForChrome158
  # 元の reset! と同じ。片付ける前のページの場所を覚えておき、最後の消し方だけを変える
  def reset!
    return unless @browser

    switch_to_window(window_handles.first)
    window_handles.slice(1..).each { |win| close_window(win) }
    return super if chromedriver_version < 73

    timer = Capybara::Helpers.timer(expire_in: 10)
    begin
      origin = current_origin
      clear_storage unless uniform_storage_clear?
      @browser.navigate.to("about:blank")
      wait_for_empty_page(timer)
    rescue *unhandled_alert_errors
      accept_unhandled_reset_alert
      retry
    end

    clear_browser_data(origin)
  end

  private

  def clear_browser_data(origin)
    execute_cdp("Storage.clearDataForOrigin", origin: "*", storageTypes: storage_types_to_clear)
  rescue Selenium::WebDriver::Error::InvalidArgumentError
    # "*" を断られたら、クッキーは全部、ローカルの保存はそのページの場所の分だけ消す
    execute_cdp("Network.clearBrowserCookies")
    return unless origin && clear_all_storage?

    execute_cdp("Storage.clearDataForOrigin", origin: origin, storageTypes: "local_storage")
  end

  def current_origin
    uri = URI.parse(current_url.to_s)
    "#{uri.scheme}://#{uri.host}:#{uri.port}" if uri.scheme&.start_with?("http")
  rescue URI::InvalidURIError
    nil
  end
end

if Gem::Version.new(Capybara::VERSION) <= Gem::Version.new("3.40.0")
  Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeResetForChrome158)
end

# ブラウザ(Chrome を画面なしで)を動かして確かめるテスト。bin/rails test:system で流す(CI の system-test)
class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  # 画面が変わるのを待つ長さ。既定の2秒だと、CI で最初の画面を出すのに時間がかかったときに、操作は届いているのに落ちる
  # (2026-12-24。main でも別のテストが同じ形で落ちた)。出たらすぐ先へ進むので、ふだんの長さは変わらない
  Capybara.default_max_wait_time = 10

  driven_by :selenium, using: :headless_chrome, screen_size: [ 1280, 900 ] do |options|
    options.add_argument("--log-net-log=#{ENV["NETLOG"]}") if ENV["NETLOG"]
    options.add_preference("profile.password_manager_leak_detection", false) unless ENV["LEAK_CHECK"] == "on"
    if ENV["LEAK_CHECK"] == "all_off"
      options.add_preference("credentials_enable_service", false)
      options.add_preference("profile.password_manager_enabled", false)
    end
  end

  # 確認用(取り込む前に消す): 落ちたときのブラウザの状態を書き出す
  teardown do
    if ENV["NETLOG"] && !passed?
      b = page.driver.browser
      b.execute_script("window.__hit=[]; for(const t of ['pointermove','mousedown','click'])addEventListener(t,e=>window.__hit.push(t),true)")
      b.find_element(css: ".site-footer").click
      sleep 0.2
      state = b.execute_script("return [window.__hit, document.hasFocus(), document.visibilityState, innerWidth, innerHeight, location.pathname]")
      b.execute_script("document.querySelector('.site-footer').click()")
      js = b.execute_script("return window.__hit")
      targets = b.execute_cdp("Target.getTargets")["targetInfos"].map { |t| [ t["type"], t["url"][0, 90] ] }
      puts "STATE native=#{state.inspect} js=#{js.inspect} targets=#{targets.inspect}"
    end
  end

  # 本番と同じく CSRF の確かめを入れて流す(画面のフォーム・JS がトークンを正しく送っているかも確かめる)
  setup do
    @allow_forgery_protection = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
  end
  teardown { ActionController::Base.allow_forgery_protection = @allow_forgery_protection }

  # ログインの画面から入る(パスワードは fixture の "password")。ログインした人の会社の現場1で使う
  def log_in_as(user)
    visit new_session_path
    fill_in "メールアドレス", with: user.email_address
    fill_in "パスワード", with: "password"
    click_button "ログイン"
    assert_no_current_path new_session_path
  end
end
