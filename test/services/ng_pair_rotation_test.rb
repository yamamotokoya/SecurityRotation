require "test_helper"

# 休憩回しが「ローテーションごと」の現場では、NGペアの2人を同じローテーションに入れない(作り手の決め 2026-12-01。
# StaffAllocator の先頭)。全体で回す現場は今までどおり、同じ配置場所に入れないだけ
class NgPairRotationTest < ActiveSupport::TestCase
  setup do
    @date = Date.new(2026, 10, 30)
    Current.site = sites(:one)
    sites(:one).update!(shared_relief: false)
  end

  def rotation(code, *names) = names.map { |name| Post.create!(name:, required_count: 1, rotation_type: "multi_post", rotation_group_code: code) }
  def staff(name) = Staff.create!(name:, staff_type: "アルバイト")

  def allocate(posts, staffs) = StaffAllocator.new(posts:, staffs:, date: @date).call
  def warnings(result, post) = result.notes.dig(post.id.to_s, "warnings") || []

  # 余った人を配ったあとの、ローテーションごとの顔ぶれ(名前)
  def members_after_relief(posts, staffs, assignments)
    data = RotationScheduleGenerator.build_cluster_data(posts, staffs, assignments, date: @date)
    data.to_h { |key, d| [ key.last, d[:staffs].map(&:name) ] }
  end

  test "ローテーションごとの現場では、自動配置で NGペアの2人を同じローテーションの別の配置場所に入れない" do
    east1, east2 = rotation("東園", "東1", "東2")
    west1, west2 = rotation("西園", "西1", "西2")
    a, b, c, d = %w[青木 坂井 千田 堂本].map { |name| staff(name) }
    NgPair.create!(staff: a, ng_staff: b)

    result = allocate([ east1, east2, west1, west2 ], [ a, b, c, d ])

    assert_equal [ a.id ], result.assignments[east1.id.to_s]
    assert_equal [ c.id ], result.assignments[east2.id.to_s]
    assert_includes [ west1, west2 ].flat_map { |post| result.assignments[post.id.to_s] }, b.id
    assert_equal "同じローテーションの青木さんと NGペアの坂井さんを避け、C の千田さんを選択",
                 result.notes.dig(east2.id.to_s, "reasons", c.id.to_s).first
    assert_empty warnings(result, east2)
  end

  test "全体で回す現場では、今までどおり同じローテーションの別の配置場所には入る" do
    sites(:one).update!(shared_relief: true)
    east1, east2 = rotation("東園", "東1", "東2")
    west1, west2 = rotation("西園", "西1", "西2")
    a, b, c, d = %w[青木 坂井 千田 堂本].map { |name| staff(name) }
    NgPair.create!(staff: a, ng_staff: b)

    result = allocate([ east1, east2, west1, west2 ], [ a, b, c, d ])

    assert_equal [ a.id ], result.assignments[east1.id.to_s]
    assert_equal [ b.id ], result.assignments[east2.id.to_s]
  end

  test "NGペアの無い現場は、ローテーションごとでも全体で回すときと同じ配置になる" do
    posts = rotation("東園", "東1", "東2") + rotation("西園", "西1", "西2")
    staffs = %w[青木 坂井 千田 堂本].map { |name| staff(name) }

    apart = allocate(posts, staffs)
    sites(:one).update!(shared_relief: true)
    together = allocate(posts, staffs)

    assert_equal together.assignments, apart.assignments
    assert_equal together.notes, apart.notes
  end

  test "同じローテーションに入れるしかないときは入れて、警告を残す" do
    east1, east2 = rotation("東園", "東1", "東2")
    a, b = %w[青木 坂井].map { |name| staff(name) }
    NgPair.create!(staff: b, ng_staff: a)

    result = allocate([ east1, east2 ], [ a, b ])

    assert_equal [ a.id ], result.assignments[east1.id.to_s]
    assert_equal [ b.id ], result.assignments[east2.id.to_s]
    assert_includes warnings(result, east2), "NGペアの青木さんと坂井さんが同じローテーション「東園」に入っています"
  end

  test "交代ありの配置は、ローテーションではないので同じ配置場所に入れないだけ" do
    single1 = Post.create!(name: "正門", required_count: 1, rotation_type: "single_post")
    single2 = Post.create!(name: "裏門", required_count: 1, rotation_type: "single_post")
    a, b = %w[青木 坂井].map { |name| staff(name) }
    NgPair.create!(staff: a, ng_staff: b)

    result = allocate([ single1, single2 ], [ a, b ])

    assert_equal [ a.id ], result.assignments[single1.id.to_s]
    assert_equal [ b.id ], result.assignments[single2.id.to_s]
    assert_empty warnings(result, single2)
  end

  test "ローテーションごとの現場では、休憩回しの人を NGペアの相手がいないローテーションへ回す" do
    east1, east2 = rotation("東園", "東1", "東2")
    west1, west2 = rotation("西園", "西1", "西2")
    a, c, d, e, b, f = %w[青木 千田 堂本 江口 坂井 船木].map { |name| staff(name) }
    NgPair.create!(staff: a, ng_staff: b)
    assignments = { east1.id.to_s => [ a.id ], east2.id.to_s => [ c.id ], west1.id.to_s => [ d.id ], west2.id.to_s => [ e.id ] }

    members = members_after_relief([ east1, east2, west1, west2 ], [ a, c, d, e, b, f ], assignments)

    # 人数がそろっているときは先の「東園」へ回すところを、相手のいない「西園」へ
    assert_equal %w[青木 千田 船木], members["東園"]
    assert_equal %w[堂本 江口 坂井], members["西園"]
  end

  test "全体で回す現場では、休憩回しの人の振り分けは今までどおり" do
    sites(:one).update!(shared_relief: true)
    east1, east2 = rotation("東園", "東1", "東2")
    west1, west2 = rotation("西園", "西1", "西2")
    a, c, d, e, b, f = %w[青木 千田 堂本 江口 坂井 船木].map { |name| staff(name) }
    NgPair.create!(staff: a, ng_staff: b)
    assignments = { east1.id.to_s => [ a.id ], east2.id.to_s => [ c.id ], west1.id.to_s => [ d.id ], west2.id.to_s => [ e.id ] }

    members = members_after_relief([ east1, east2, west1, west2 ], [ a, c, d, e, b, f ], assignments)

    assert_equal %w[青木 千田 坂井], members["東園"]
    assert_equal %w[堂本 江口 船木], members["西園"]
  end

  test "休憩回しの人を回せるローテーションが相手のいる所しかなければ、そこへ回す" do
    east1, east2 = rotation("東園", "東1", "東2")
    a, c, b = %w[青木 千田 坂井].map { |name| staff(name) }
    NgPair.create!(staff: a, ng_staff: b)

    members = members_after_relief([ east1, east2 ], [ a, c, b ], { east1.id.to_s => [ a.id ], east2.id.to_s => [ c.id ] })

    assert_equal %w[青木 千田 坂井], members["東園"]
  end
end
