require "test_helper"

# ブラウザ(Chrome を画面なしで)を動かして確かめるテスト。bin/rails test:system で流す(CI の system-test)
class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [ 1280, 900 ]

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
