require "application_system_test_case"

# 出勤登録の［チェックをつけた人を出勤にする］(勤務を分けた現場。bulk_select_controller.js)
class BulkAttendanceSystemTest < ApplicationSystemTestCase
  setup do
    # ログインした直後に開く現場(ApplicationController#set_site と同じ決め方)に、勤務とスタッフを作る
    @site = users(:one).accessible_sites.order(:id).first
    @site.update!(start_time: Time.zone.parse("06:00"), end_time: Time.zone.parse("23:00"))
    Current.set(site: @site) do
      @early = SiteShift.create!(site: @site, start_time: Time.zone.parse("06:00"), end_time: Time.zone.parse("14:00"), position: 0)
      @late = SiteShift.create!(site: @site, start_time: Time.zone.parse("14:00"), end_time: Time.zone.parse("23:00"), position: 1)
      @ito, @suzuki = %w[伊藤 鈴木].map { |name| Staff.create!(name:) }
    end
    log_in_as users(:one)
  end

  test "早番にまとめて出勤にした人を、続けて遅番にも選べる" do
    register_in_turn(@early, @late)
  end

  test "遅番にまとめて出勤にした人を、続けて早番にも選べる" do
    register_in_turn(@late, @early)
  end

  test "「休みの人を全て」は、ほかの勤務に出勤の人には付けない" do
    Current.set(site: @site) { @ito.attend_on!(Date.current, @early) }
    open_attendance
    choose_shift @late
    find(".attendance-pick-all input").check
    assert_not find("#pick_staff_#{@ito.id}").checked?
    assert find("#pick_staff_#{@suzuki.id}").checked?
  end

  private

  # 画面の JS が動き出す(0人のうちはボタンが押せなくなる)まで待つ
  def open_attendance
    visit staffs_path
    assert_selector "#bulk-attend-form button:disabled", wait: 10
  end

  def choose_shift(shift)
    find("#bulk_attend_shift option[value='#{shift.id}']").select_option
  end

  # 確認はページの中のダイアログ(confirm_dialog.js)で出る
  def submit_bulk
    click_button "チェックをつけた人を出勤にする"
    within(".confirm-dialog") { click_button "OK" }
  end

  def register_in_turn(first, second)
    pick = "#pick_staff_#{@ito.id}"
    open_attendance
    choose_shift first
    find(pick).check
    submit_bulk
    assert_selector "##{ActionView::RecordIdentifier.dom_id(@ito)} .shift-switch.is-on", count: 1

    choose_shift first
    assert_no_selector pick # もう入っている勤務
    choose_shift second
    find(pick).check
    page.save_screenshot(ENV["SHOT"]) if ENV["SHOT"]
    submit_bulk
    assert_selector "##{ActionView::RecordIdentifier.dom_id(@ito)} .shift-switch.is-on", count: 2
    assert_no_selector pick
  end
end
