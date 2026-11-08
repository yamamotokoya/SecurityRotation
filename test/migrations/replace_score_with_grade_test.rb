require "test_helper"
require Rails.root.join("db/migrate/20261107100000_replace_score_with_grade")

# 以前の「慣れ度スコア」のデータ(スコア補正・目標スコア)を、評価 S〜D の仕組みに引き継ぐ
class ReplaceScoreWithGradeTest < ActiveSupport::TestCase
  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { ReplaceScoreWithGrade.new.migrate(direction) }
    [ Site, SiteStaff, Post ].each(&:reset_column_information)
  end

  teardown { [ Site, SiteStaff, Post ].each(&:reset_column_information) }

  test "スコア補正(±3以上)は手で付けた評価に、目標スコアは重要の印とA以上の人数に移り、古い列はそのまま残る" do
    plus = Staff.create!(name: "補正プラス3")
    light_plus = Staff.create!(name: "補正プラス2")
    minus = Staff.create!(name: "補正マイナス3")
    light_minus = Staff.create!(name: "補正マイナス1")
    zero = Staff.create!(name: "補正ゼロ")
    none = Staff.create!(name: "補正なし")
    posts = {
      none: Post.create!(name: "目標なし", required_count: 2, rotation_type: "single_post"),
      low: Post.create!(name: "目標5", required_count: 2, rotation_type: "single_post"),
      eight: Post.create!(name: "目標8", required_count: 2, rotation_type: "single_post"),
      ten: Post.create!(name: "目標10", required_count: 1, rotation_type: "single_post"),
      high: Post.create!(name: "目標20", required_count: 3, rotation_type: "single_post")
    }

    migrate(:down)
    conn = ActiveRecord::Base.connection
    { plus => 3, light_plus => 2, minus => -3, light_minus => -1, zero => 0, none => nil }.each do |staff, value|
      conn.execute("UPDATE site_staffs SET score_adjustment = #{value.nil? ? 'NULL' : value} WHERE staff_id = #{staff.id}")
    end
    { none: nil, low: 5, eight: 8, ten: 10, high: 20 }.each do |key, value|
      conn.execute("UPDATE posts SET min_score = #{value.nil? ? 'NULL' : value} WHERE id = #{posts[key].id}")
    end
    conn.execute("UPDATE sites SET staff_sort = 'score' WHERE id = #{sites(:one).id}")

    migrate(:up)

    override = ->(staff) { SiteStaff.find_by!(site: sites(:one), staff:).grade_override }
    assert_equal "A", override.(plus)
    assert_nil override.(light_plus), "軽い補正は自動"
    assert_equal "D", override.(minus)
    assert_nil override.(light_minus), "軽いマイナスで要注意人物にはしない"
    assert_nil override.(zero), "0 は自動"
    assert_nil override.(none), "なしは自動"

    conditions = posts.transform_values { |post| post.reload.then { |p| [ p.important?, p.min_a_count ] } }
    assert_equal [ false, 0 ], conditions[:none]
    assert_equal [ false, 0 ], conditions[:low]
    assert_equal [ false, 1 ], conditions[:eight]
    assert_equal [ true, 1 ], conditions[:ten]
    assert_equal [ true, 2 ], conditions[:high], "8点ごとに1人。必要人数までにする"

    assert_equal "grade", sites(:one).reload.staff_sort
    assert_equal [ 30, 90, 90 ], sites(:one).then { |s| [ s.grade_b_days, s.grade_a_days, s.grade_drop_gap_days ] }
    assert_equal 20, posts[:high].reload.min_score, "古い列は消さずに残す"
    assert_equal(-3, SiteStaff.find_by!(site: sites(:one), staff: minus).score_adjustment)
  end

  test "戻すと足した列が消え、並び順の既定も元に戻る" do
    sites(:one).update!(staff_sort: "grade")

    migrate(:down)
    assert_not SiteStaff.column_names.include?("grade_override")
    assert_not Post.column_names.include?("important")
    assert_not Site.column_names.include?("grade_a_days")
    assert_equal "score", ActiveRecord::Base.connection.select_value("SELECT staff_sort FROM sites WHERE id = #{sites(:one).id}")

    migrate(:up)
    assert SiteStaff.column_names.include?("grade_override")
  end
end
