require "test_helper"

class StaffListSortTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    SiteStaff.where(site: sites(:one)).delete_all
    @yamada = Staff.create!(name: "山田 太郎", name_kana: "ヤマダ タロウ", employee_number: "10", staff_type: "アルバイト")
    @aoki = Staff.create!(name: "青木 花子", name_kana: "あおき はなこ", employee_number: "9", staff_type: "社員")
    @nokana = Staff.create!(name: "名無 権兵衛", employee_number: "A1", staff_type: "アルバイト")
    [ 1, 2, 3 ].each { |n| @nokana.work_histories.create!(work_date: Current.work_date - n) }
    @yamada.work_histories.create!(work_date: Current.work_date - 1)
  end

  def listed_names
    css_select("table.data-table tbody tr .staff-name").map(&:text)
  end

  test "furigana typed in katakana is saved in hiragana" do
    assert_equal "やまだ たろう", @yamada.reload.name_kana
  end

  test "the name order follows the furigana, with people without furigana at the end" do
    get manage_staffs_url(sort: "name")
    assert_equal [ "青木 花子", "山田 太郎", "名無 権兵衛" ], listed_names
  end

  test "the employee number order compares the digits as numbers" do
    get manage_staffs_url(sort: "employee_number")
    assert_equal [ "青木 花子", "山田 太郎", "名無 権兵衛" ], listed_names
  end

  test "the attendance order puts the people who came most in the last 30 days first" do
    get manage_staffs_url(sort: "attendance")
    assert_equal [ "名無 権兵衛", "山田 太郎", "青木 花子" ], listed_names
    assert_select "td", text: "3日"
  end

  test "評価の順は、評価が高い人から、同じ評価なら出勤が多い人から並べる" do
    @aoki.update!(grade_override: "S")
    @yamada.update!(grade_override: "D") # 出勤はあるが要注意人物はいちばん後ろ
    get manage_staffs_url(sort: "grade")

    assert_equal [ "青木 花子", "名無 権兵衛", "山田 太郎" ], listed_names
    assert_equal %w[S C D], css_select("td[data-label=評価] .grade-badge").map { |b| b.text[0] }
  end

  test "the site's default order is used, and can be changed for everyone in the site" do
    get manage_staffs_url
    assert_select ".staff-sort-tab.is-current", text: /名前順/

    patch default_sort_staffs_url, params: { sort: "attendance" }
    assert_redirected_to manage_staffs_url(sort: "attendance")
    assert_equal "attendance", sites(:one).reload.staff_sort

    get manage_staffs_url
    assert_equal "名無 権兵衛", listed_names.first
  end

  test "an unknown order is not saved" do
    patch default_sort_staffs_url, params: { sort: "bogus" }
    assert_equal "name", sites(:one).reload.staff_sort
  end

  test "the CSV import reads the furigana column" do
    file = Rack::Test::UploadedFile.new(StringIO.new("社員番号,氏名,ふりがな\n500,川口 次郎,カワグチ ジロウ\n"), "text/csv", original_filename: "roster.csv")
    post import_staffs_url, params: { file: }
    assert_select "input[type=hidden][name='rows[0][name_kana]'][value='かわぐち じろう']"
  end
end
