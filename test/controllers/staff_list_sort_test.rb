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
    get staffs_url(sort: "name")
    assert_equal [ "青木 花子", "山田 太郎", "名無 権兵衛" ], listed_names
  end

  test "the employee number order compares the digits as numbers" do
    get staffs_url(sort: "employee_number")
    assert_equal [ "青木 花子", "山田 太郎", "名無 権兵衛" ], listed_names
  end

  test "the attendance order puts the people who came most in the last 30 days first" do
    get staffs_url(sort: "attendance")
    assert_equal [ "名無 権兵衛", "山田 太郎", "青木 花子" ], listed_names
    assert_select "td", text: "3日"
  end

  test "the score order puts the highest score first" do
    @nokana.update!(score_adjustment: 50)
    get staffs_url(sort: "score")

    assert_equal "名無 権兵衛", listed_names.first
    scores = css_select("table.data-table tbody tr td:nth-child(4)").map { |td| td.text.to_i }
    assert_equal scores.sort.reverse, scores
  end

  test "the site's default order is used, and can be changed for everyone in the site" do
    get staffs_url
    assert_select ".staff-sort-tab.is-current", text: /名前順/

    patch default_sort_staffs_url, params: { sort: "attendance" }
    assert_redirected_to staffs_url(sort: "attendance")
    assert_equal "attendance", sites(:one).reload.staff_sort

    get staffs_url
    assert_equal "名無 権兵衛", listed_names.first
  end

  test "an unknown order is not saved" do
    patch default_sort_staffs_url, params: { sort: "bogus" }
    assert_equal "name", sites(:one).reload.staff_sort
  end

  test "the CSV import reads the furigana column" do
    file = Rack::Test::UploadedFile.new(StringIO.new("社員番号,氏名,ふりがな\n500,川口 次郎,カワグチ ジロウ\n"), "text/csv", original_filename: "roster.csv")
    post import_staffs_url, params: { file: }
    assert_equal "かわぐち じろう", Staff.find_by!(employee_number: "500").name_kana
  end
end
