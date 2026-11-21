require "test_helper"

# 会社の名簿にいて、この現場にまだいない人を選んで加える画面
class RosterJoinTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @aoki, @yamada, @kawa = Current.set(site: sites(:two)) do
      [ Staff.create!(name: "青木 一郎", name_kana: "あおき いちろう", employee_number: "20", branch_name: "池袋"),
        Staff.create!(name: "山田 太郎", name_kana: "やまだ たろう", employee_number: "3", branch_name: "池袋"),
        Staff.create!(name: "川口 次郎", name_kana: "かわぐち じろう", employee_number: "100", branch_name: "新宿") ]
    end
  end

  def listed_names
    css_select("table.data-table tbody tr strong").map(&:text)
  end

  test "the staff list shows how many roster people can be added, with a link to choose them" do
    get manage_staffs_url
    assert_select "a[href=?]", roster_staffs_path, text: /3名/
  end

  test "the staff list says so when everyone in the roster is already in this site" do
    SiteStaff.where(site: sites(:two)).find_each { |r| r.staff.site_staffs.find_or_create_by!(site: sites(:one)) }

    get manage_staffs_url
    assert_select "a[href=?]", roster_staffs_path, count: 0
    assert_match "会社の名簿の人は、全員この現場に入っています", response.body
  end

  test "lists only people not in this site, sorted by name or employee number, and shows where they work now" do
    get roster_staffs_url
    assert_equal [ "青木 一郎", "川口 次郎", "山田 太郎" ], listed_names
    assert_select "td", text: sites(:two).name

    get roster_staffs_url(sort: "employee_number")
    assert_equal [ "山田 太郎", "青木 一郎", "川口 次郎" ], listed_names

    get roster_staffs_url(sort: "grade")
    assert_equal [ "青木 一郎", "川口 次郎", "山田 太郎" ], listed_names, "この画面にない並び順は名前順にする"
  end

  test "filters by branch, name and employee number" do
    get roster_staffs_url(branch: "池袋", name: "ヤマ")
    assert_equal [ "山田 太郎" ], listed_names

    get roster_staffs_url(number: "１０")
    assert_equal [ "川口 次郎" ], listed_names
  end

  test "adds several checked people at once" do
    post join_staffs_url, params: { staff_ids: [ @aoki.id, @kawa.id ] }

    assert_redirected_to manage_staffs_url
    assert_equal "「青木 一郎」さん、「川口 次郎」さんをこの現場に加えました。", flash[:notice]
    assert SiteStaff.exists?(site: sites(:one), staff: @aoki)
    assert SiteStaff.exists?(site: sites(:one), staff: @kawa)
    assert_not SiteStaff.exists?(site: sites(:one), staff: @yamada)
  end

  test "asks to choose someone when nothing is checked" do
    post join_staffs_url, params: {}
    assert_equal "加えるスタッフを選んでください。", flash[:alert]
  end
end
