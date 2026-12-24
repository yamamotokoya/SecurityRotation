require "test_helper"

# 人ごとの表は、全員が横に収まる日は1枚、収まらない日はローテーションごとの表に分けて縦に並べる
# (PersonBoardHelper の先頭の「表の分け方」。2026-12-24)
class PersonBoardSectionsTest < ActionDispatch::IntegrationTest
  setup do
    ScheduleSlot.delete_all # fixture のコマは除いて見る
    @date = Date.current
    sign_in_as users(:one)
    Current.site = sites(:one)
  end

  # posts か所の配置場所を staffs 人で回すローテーションを作り、時間割まで作る
  def rotation(name, staffs:, posts: 2, minutes: 30)
    group = RotationGroup.create!(name:, rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                  end_time: Time.zone.parse("10:00"), slot_duration_minutes: minutes)
    group.post_ids = (1..posts).map do |i|
      Post.create!(name: "#{name}#{i}", rotation_type: "multi_post", rotation_group_code: name, required_count: 1)
          .tap { |post| post.post_activations.create!(active_date: @date) }.id
    end
    group.set_staffs_on!(@date, (1..staffs).map { |i| Staff.create!(name: "#{name}の人#{i}").id })
    RotationScheduleGenerator.new(group, date: @date).call
    group
  end

  def open_board
    get board_rotation_groups_url(view: "person")
    assert_response :success
  end

  def section_labels = css_select(".person-split > .person-section").map { |s| s["aria-label"] }

  test "PCでも収まらない人数の日は、ローテーションごとの表だけを出し、全員が1回ずつ並ぶ" do
    rotation("東", staffs: 7)
    rotation("西", staffs: 6)
    open_board

    assert_select ".person-whole", count: 0
    assert_equal %w[東の時間割 西の時間割], section_labels
    ids = css_select(".person-staff").map { |th| th["data-staff-id"] }
    assert_equal 13, ids.size
    assert_equal ids.uniq, ids
    # 押して入れ替える仕組みは表をまたいで1つ(表ごとに付けると、別の表の相手を選べない)
    assert_select "[data-controller~=person-edit]", count: 1 do
      assert_select ".person-section .person-table", count: 2
    end
  end

  test "スマホだけ収まらない人数の日は、1枚の表と分けた表の両方を作り、画面の幅で片方だけ出す" do
    rotation("東", staffs: 4)
    rotation("西", staffs: 3)
    open_board

    assert_select ".person-tables.person-fit-7" do
      assert_select ".person-whole .person-table", count: 1
      assert_select ".person-split .person-table", count: 2
    end
  end

  test "スマホでも収まる人数の日・ローテーションが1つの日は、1枚の表だけ" do
    rotation("東", staffs: 12)
    open_board

    assert_select ".person-split", count: 0
    assert_select ".person-whole .person-table", count: 1
    assert_select "[class*='person-fit-']", count: 0
  end

  test "1〜2人だけのローテーションが2つ以上あれば「その他の配置」にまとめ、名前は表の見出しに残す" do
    rotation("東", staffs: 9)
    rotation("西", staffs: 2)
    rotation("南", staffs: 2)
    open_board

    assert_equal %w[東の時間割 その他の配置の時間割], section_labels
    assert_select ".person-section:last-child" do
      assert_select ".person-section-title", text: "その他の配置"
      assert_select ".person-group-name", count: 2
    end
  end

  test "「その他の配置」がPCの1枚に収まらない人数なら、番号を付けて分ける" do
    6.times { |i| rotation("小#{i + 1}", staffs: 2) }
    open_board

    assert_equal %w[その他の配置（1）の時間割 その他の配置（2）の時間割], section_labels
    assert_equal [ 10, 2 ], css_select(".person-section").map { |s| s.css(".person-staff").size }
  end

  test "分けた表の時刻の行と分の変更は、そのローテーションの分だけ" do
    east = rotation("東", staffs: 7, minutes: 30)
    west = rotation("西", staffs: 6, minutes: 40)
    open_board

    tables = css_select(".person-section")
    assert_equal %w[08:00 08:30 09:00 09:30], tables[0].css(".person-time-start").map { |e| e.text.strip }
    assert_equal %w[08:00 08:40 09:20], tables[1].css(".person-time-start").map { |e| e.text.strip }
    [ east, west ].zip(tables).each do |group, table|
      assert_includes table.to_html, update_time_slot_rotation_group_path(group)
      ([ east, west ] - [ group ]).each { |other| assert_not_includes table.to_html, update_time_slot_rotation_group_path(other) }
    end
  end
end
