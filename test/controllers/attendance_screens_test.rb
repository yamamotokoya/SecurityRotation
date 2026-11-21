require "test_helper"

# 出勤登録(毎日の画面。staffs#index)と、スタッフの登録・編集(staffs#manage)・上のメニューの設定▾(ROADMAP 2-15)
class AttendanceScreensTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    SiteStaff.where(site: sites(:one)).delete_all
    @yamada = Staff.create!(name: "山田 太郎", name_kana: "やまだ たろう", employee_number: "1001")
    @aoki = Staff.create!(name: "青木 花子", employee_number: "1002")
    @yamada.work_histories.create!(work_date: Date.current)
  end

  test "出勤登録: 見出し・出勤と必要人数・1人1行のスイッチ。［編集］［削除］は出さない" do
    Post.create!(name: "検証正門", rotation_type: "single_post", required_count: 2, base_post: true)
    get staffs_url

    assert_select "h1", text: "本日の出勤登録"
    assert_select ".attendance-total", text: /出勤\s*1\s*人.*必要\s*2\s*人/m
    assert_select ".attendance-short", text: "あと1人"
    assert_select "#staff_#{@yamada.id} form[action=?] button.day-switch-on[role=switch][aria-checked=true]", toggle_attendance_staff_path(@yamada)
    assert_select "#staff_#{@aoki.id} button.day-switch-off[aria-checked=false]", text: /休み/
    assert_select "a[href=?]", edit_staff_path(@aoki), count: 0
    assert_select "a[data-turbo-method=delete]", count: 0
    assert_select "a.btn[href=?]", manage_staffs_path, text: /スタッフの登録・編集/
  end

  test "出勤登録: 名前で探せる(ふりがなでも)。社員番号・所属先・並べ替えの欄は出さない" do
    get staffs_url(name: "ヤマダ")
    assert_select ".attendance-row", 1
    assert_select ".attendance-row .staff-name", text: "山田 太郎"
    assert_select "input[name=number]", count: 0
    assert_select "select[name=branch]", count: 0
    assert_select ".staff-sort-tabs", count: 0

    get staffs_url(name: "いない人")
    assert_select ".attendance-empty", text: /当てはまるスタッフはいません/
  end

  test "出勤登録: ページを分けず、全員を1ページに出す" do
    30.times { |n| Staff.create!(name: "検証 #{n}", employee_number: "T#{n}") }
    get staffs_url
    assert_select ".attendance-row", 32
    assert_select ".posts-pagination", count: 0
  end

  test "出勤登録: スタッフがいないときは、登録・編集の画面へ案内する" do
    SiteStaff.where(site: sites(:one)).delete_all
    get staffs_url
    assert_select ".empty-state a[href=?]", manage_staffs_path
    assert_select ".daily-plan-card", count: 0
  end

  test "スイッチで出勤・休みを切り替えると、出勤登録へ戻る" do
    post toggle_attendance_staff_url(@aoki), headers: { "Referer" => staffs_url }
    assert_redirected_to staffs_url
    assert @aoki.work_histories.exists?(work_date: Date.current)
  end

  test "スタッフの登録・編集: 一覧に資格と［編集］［削除］、オレンジは［＋ スタッフを登録］だけ。出勤の切り替えは出さない" do
    qualification = Qualification.create!(name: "検証の資格")
    @aoki.qualifications << qualification
    get manage_staffs_url

    assert_select "h1", text: "スタッフの登録・編集"
    assert_select ".btn-primary", 1
    assert_select "a.btn-primary[href=?]", new_staff_path
    assert_select "td.staff-qualifications", text: "検証の資格"
    assert_select "a[href=?]", edit_staff_path(@aoki)
    assert_select "a[data-turbo-method=delete][href=?]", staff_path(@aoki)
    assert_select ".day-switch", count: 0
    assert_select "#bulk-attend-form", count: 0
  end

  test "上のメニュー: 出勤登録から並び、最初に決める画面は設定▾の中" do
    get staffs_url
    assert_equal %w[出勤登録 配置場所 自動配置 時間割 記録 トラブル報告], css_select(".navbar-links a.nav-link").map { |a| a.text.strip }
    assert_select ".navbar-links a.nav-link-active", text: "出勤登録"
    assert_select "details.nav-settings > summary", text: /設定/
    assert_select ".nav-settings-panel a[href=?]", manage_staffs_path, text: "スタッフの登録・編集"
    assert_select ".nav-settings-panel a[href=?]", manage_posts_path, text: "配置場所の登録・編集"
    assert_select ".nav-settings-panel a[href=?]", rotation_groups_path, text: "ローテーションの登録・編集"
    assert_select ".nav-settings-panel a[href=?]", relief_setting_path, text: "休憩回しの登録"
    assert_select ".nav-settings-panel a[href=?]", qualifications_path, text: "資格"
    assert_equal %w[スタッフの登録・編集 配置場所の登録・編集 ローテーションの登録・編集 休憩回しの登録 資格 会社の設定],
                 css_select(".nav-settings-panel a").map { |a| a.text.strip }
    assert_select ".nav-settings-panel a[href=?]", organization_path, text: "会社の設定"
    assert_select ".nav-settings-panel a", text: "お支払い", count: 0 # complimentary の会社
    assert_select ".nav-account a[href=?]", organization_path, count: 0
  end

  test "上のメニュー: 設定の中の画面を開いているときは「設定」を今いる印にする" do
    get manage_staffs_url
    assert_select "summary.nav-settings-toggle.nav-link-active[aria-current=page]"
    assert_select ".nav-settings-panel a.is-current", text: "スタッフの登録・編集"
    assert_select ".navbar-links a.nav-link-active", count: 0

    get qualifications_url
    assert_select "summary.nav-settings-toggle.nav-link-active"

    get posts_url
    assert_select "summary.nav-settings-toggle.nav-link-active", count: 0
    assert_select ".navbar-links a.nav-link-active", text: "配置場所"
  end

  test "上のメニュー: 責任者には会社の設定・お支払いを出さない" do
    sign_in_as users(:two)
    get staffs_url
    assert_select ".nav-settings-panel a", text: "会社の設定", count: 0
    assert_select ".nav-settings-panel a", text: "お支払い", count: 0
    assert_select ".nav-settings-panel a", text: "スタッフの登録・編集"
  end
end
