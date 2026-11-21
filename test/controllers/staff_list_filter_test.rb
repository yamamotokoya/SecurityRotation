require "test_helper"

class StaffListFilterTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    SiteStaff.where(site: sites(:one)).delete_all
    Staff.create!(name: "山田 太郎", name_kana: "やまだ たろう", employee_number: "1001", branch_name: "池袋")
    Staff.create!(name: "山口 花子", employee_number: "2001", branch_name: "新宿")
    Staff.create!(name: "青木 一郎", employee_number: "1002", branch_name: "池袋")
  end

  def listed_names
    css_select("table.data-table tbody tr .staff-name").map(&:text)
  end

  test "filters by branch" do
    get manage_staffs_url(branch: "池袋")
    assert_equal [ "山田 太郎", "青木 一郎" ].sort, listed_names.sort
    assert_select ".staff-sort-bar", text: /3 名中 2 名/
  end

  test "filters by part of the name, ignoring spaces, and also by furigana in katakana" do
    get manage_staffs_url(name: "山")
    assert_equal [ "山口 花子", "山田 太郎" ].sort, listed_names.sort

    get manage_staffs_url(name: "田太")
    assert_equal [ "山田 太郎" ], listed_names

    get manage_staffs_url(name: "ヤマダ")
    assert_equal [ "山田 太郎" ], listed_names
  end

  test "filters by part of the employee number, even when typed in full-width" do
    get manage_staffs_url(number: "１００")
    assert_equal [ "山田 太郎", "青木 一郎" ].sort, listed_names.sort
  end

  test "combines the conditions and keeps the sort order" do
    get manage_staffs_url(branch: "池袋", number: "2", sort: "employee_number")
    assert_equal [ "青木 一郎" ], listed_names
    assert_select "input[type=hidden][name=sort][value=employee_number]"
    assert_select "a.staff-sort-tab[href*='branch=']", 4
  end

  test "shows a message when nobody matches" do
    get manage_staffs_url(name: "存在しない")
    assert_empty listed_names
    assert_select "td", text: "条件に当てはまるスタッフはいません。"
  end
end
