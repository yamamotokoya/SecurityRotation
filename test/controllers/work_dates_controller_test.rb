require "test_helper"

class WorkDatesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "翌日・前日・今日・日付指定で編集中の日付を切り替えられる" do
    patch work_date_path, params: { shift: "next" }
    get rotation_path
    assert_select "h1.page-title", text: "明日の配置"
    tomorrow = Date.current.tomorrow
    assert_select ".work-date-current", text: /#{tomorrow.month}月#{tomorrow.day}日/

    patch work_date_path, params: { shift: "prev" }
    patch work_date_path, params: { shift: "prev" }
    get rotation_path
    assert_select "h1.page-title", text: "昨日の配置"

    # 「明日」「昨日」と呼ばれない日にする(決まった日付だと、その日の前後だけテストが落ちる)
    later = Date.current + 10
    patch work_date_path, params: { date: later.iso8601 }
    get rotation_path
    assert_select "h1.page-title", text: "#{later.month}月#{later.day}日(#{%w[日 月 火 水 木 金 土][later.wday]})の配置"

    patch work_date_path, params: { shift: "today" }
    get rotation_path
    assert_select "h1.page-title", text: "本日の配置"
  end

  test "不正な日付は無視して元の日付のまま" do
    patch work_date_path, params: { date: "not-a-date" }
    assert_equal "日付の指定が正しくありません。", flash[:alert]
    get rotation_path
    assert_select "h1.page-title", text: "本日の配置"
  end

  test "自動割り当ての結果は日付ごとに保存され、別の日付の結果を上書きしない" do
    staff = Staff.create!(name: "日付検証", employee_number: "wd-1", staff_type: "社員")
    post_record = Post.create!(name: "日付検証ポスト", required_count: 1, rotation_type: "single_post")
    post_record.post_activations.create!(active_date: Date.current)
    staff.work_histories.create!(work_date: Date.current)

    post daily_plan_rotation_path, params: { policy: "standard" }
    today = WorkDay.find_by!(date: Date.current)
    assert_equal [ staff.id ], today.assignments[post_record.id.to_s]

    # 明日はポストも出勤者も未登録なので、自動配置はせずに足りないものを知らせる。今日の割り当ては残ったまま
    patch work_date_path, params: { shift: "next" }
    post daily_plan_rotation_path, params: { policy: "balanced_pair" }
    assert_match "の配置場所と出勤者が選ばれていません（赤い手順）", flash[:alert]
    assert_empty WorkDay.find_by(date: Date.current.tomorrow)&.assignments.to_h
    assert_equal [ staff.id ], today.reload.assignments[post_record.id.to_s]
  end

  test "明日の出勤登録は今日の出勤状況に影響しない" do
    staff = Staff.create!(name: "出勤検証", employee_number: "wd-2")

    patch work_date_path, params: { shift: "next" }
    post toggle_attendance_staff_path(staff)
    assert_match(/明日の『出勤』/, flash[:notice])

    assert staff.work_histories.exists?(work_date: Date.current.tomorrow)
    assert_not staff.work_histories.exists?(work_date: Date.current)
  end

  test "選んだ日付は選んだ日のうちだけ。翌日に開くと今日に戻る(前の日の時間割を作ってしまわないように)" do
    travel_to Time.zone.local(2026, 12, 10, 18, 0) do
      patch work_date_path, params: { shift: "prev" }
      get rotation_path
      assert_select "h1.page-title", text: "昨日の配置"
    end

    travel_to Time.zone.local(2026, 12, 11, 8, 0) do
      get rotation_path
      assert_select "h1.page-title", text: "本日の配置"
    end
  end

  test "ログアウトして別の人がログインしても、前の人が選んだ日付を持ち越さない" do
    patch work_date_path, params: { shift: "prev" }
    get rotation_path
    assert_select "h1.page-title", text: "昨日の配置"

    delete session_path
    post session_path, params: { email_address: users(:one).email_address, password: "password" }
    get rotation_path
    assert_select "h1.page-title", text: "本日の配置"
  end
end
