require "test_helper"

# 会社の名簿から消した人(退職)の出勤の記録(WorkHistory の先頭)
class RetiredWorkHistoryTest < ActiveSupport::TestCase
  setup do
    travel_to Time.zone.local(2026, 11, 12, 9, 0)
    @today = Date.current
    @leaver = Staff.create!(name: "辞める 太郎", employee_number: "Q001", staff_type: "アルバイト", branch_name: "上野支社")
    @leaver.join_current_site!
    [ @today - 2, @today - 1, @today, @today + 1 ].each { |d| @leaver.work_histories.create!(work_date: d) }
    Current.set(site: sites(:two)) do
      @leaver.join_current_site!
      @leaver.work_histories.create!(work_date: @today - 3)
    end
  end

  def retire! = Current.set(site: nil) { @leaver.destroy_from_roster!(reason: "retired") }

  test "名簿から消しても、今日までの出勤の記録は控えつきで残り、明日からの出勤は消える" do
    retire!

    assert_not Staff.unscoped.exists?(@leaver.id)
    rows = WorkHistory.unscoped.retired.order(:work_date)
    assert_equal [ @today - 3, @today - 2, @today - 1, @today ], rows.map(&:work_date)
    assert_equal [ sites(:two).id, sites(:one).id, sites(:one).id, sites(:one).id ], rows.map(&:site_id)
    rows.each do |row|
      assert_nil row.staff_id
      assert_equal [ "辞める 太郎", "Q001", "アルバイト", "上野支社", @today ],
                   [ row.staff_name, row.employee_number, row.staff_type, row.branch_name, row.retired_on ]
    end
  end

  test "間違えて登録した人として消すと、出勤の記録もすべて消える" do
    Current.set(site: nil) { @leaver.destroy_from_roster!(reason: "mistake") }
    assert_not Staff.unscoped.exists?(@leaver.id)
    assert_empty WorkHistory.unscoped.retired
    assert_not WorkHistory.unscoped.exists?(staff_id: @leaver.id)
  end

  test "理由が分からなければ消さない" do
    [ nil, "", "other" ].each do |reason|
      assert_raises(ArgumentError) { @leaver.destroy_from_roster!(reason:) }
    end
    assert Staff.exists?(@leaver.id)
    assert_equal 4, @leaver.work_histories.count
  end

  test "名簿にいる人の出勤の記録には控えを書かない" do
    other = staffs(:one).work_histories.create!(work_date: @today)
    retire!
    other.reload
    assert_equal staffs(:one).id, other.staff_id
    assert_nil other.staff_name
    assert_nil other.retired_on
  end

  test "退職者の出勤は、今日の出勤・出勤人数の上限・出勤日数の並べ替えに数えない" do
    staffs(:one).work_histories.create!(work_date: @today)
    retire!

    assert_equal [ staffs(:one).id ], Staff.attending_on(@today).ids
    assert_equal 1, AttendanceLimit.new(@today, organization: organizations(:one)).attending_count
    order = StaffListOrder.new(Staff.in_current_site.to_a, key: "attendance", date: @today)
    assert_equal 1, order.attendance_count(staffs(:one))
  end

  test "同じ社員番号で入れ直した人は別の人。前の出勤日数は引き継がず、取り込みもエラーにならない" do
    sites(:one).update!(grade_b_days: 2, grade_a_days: 5)
    Current.site = sites(:one).reload
    retire!

    again = nil
    assert_nothing_raised do
      again = Staff.upsert_from_roster_row!(employee_number: "Q001", name: "辞める 太郎", branch_name: "上野支社")
    end
    assert_not_equal @leaver.id, again.id
    # 今日の出勤は新しい人に付き、退職者の今日の記録とは別に残る
    assert again.work_histories.exists?(work_date: @today)
    assert_equal 1, WorkHistory.retired.where(work_date: @today).count
    assert_equal [ again.id ], Staff.attending_on(@today).where(employee_number: "Q001").ids

    grade = again.grade_on(@today + 1)
    assert_equal [ "C", 1 ], [ grade.letter, grade.days ]
  end

  test "評価の計算・自動配置に退職者の出勤は入らない" do
    staffs(:one).work_histories.create!(work_date: @today)
    days_before = ScoreBook.new([ staffs(:one) ], @today + 1).grade(staffs(:one)).days
    retire!

    book = ScoreBook.new(Staff.attending_on(@today).to_a, @today + 1)
    assert_equal days_before, book.grade(staffs(:one)).days

    post = Post.create!(name: "正面ゲート", required_count: 2, rotation_type: "single_post")
    result = StaffAllocator.new(posts: [ post ], staffs: Staff.attending_on(@today).to_a, date: @today).call
    assert_equal [ staffs(:one).id ], result.assignments[post.id.to_s]
  end

  test "退職者の行も、ほかの現場からは見えない(現場ごとの絞り込み)" do
    retire!
    Current.set(site: sites(:two)) { assert_equal [ @today - 3 ], WorkHistory.retired.pluck(:work_date) }
    Current.set(site: sites(:other)) { assert_empty WorkHistory.retired }
  end
end
