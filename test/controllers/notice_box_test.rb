require "test_helper"

# 時間割の上の知らせを、表の上に並べず「お知らせ（◯件）」のボタンにまとめる(rotation_groups/_notice_box)。
# 押すと開いて一覧が出る。強い知らせ(休憩0分など)があるときはボタンを目立たせる。知らせが無ければボタンも出さない
class NoticeBoxTest < ActionDispatch::IntegrationTest
  setup do
    # ここでは「ローテーションごと・配置場所ごとに付ける」(Site#shared_relief 切)の現場として確かめる(標準の「現場全体」は shared_relief_standard_test)
    Site.update_all(shared_relief: false)
    sites(:one).reload
    sign_in_as users(:one)
    @date = Date.current
  end

  def group_with(name, staff_count)
    post = Post.create!(name: "#{name}の持ち場", rotation_type: "single_post", required_count: 1)
    post.post_activations.create!(active_date: @date)
    group = RotationGroup.create!(name:, rotation_type: "single_post", start_time: Time.zone.parse("08:00"),
                                  end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    group.post_ids = [ post.id ]
    group.set_staffs_on!(@date, staff_count.times.map { |i| Staff.create!(name: "#{name}#{i + 1}").id })
    RotationScheduleGenerator.new(group, date: @date).call
    group
  end

  test "班の知らせは、班の表の上の「お知らせ（◯件）」にまとまり、休憩0分の人がいるとボタンを目立たせる" do
    alone = group_with("一人班", 1)

    get rotation_group_url(alone)
    assert_response :success
    assert_select "#rotation-board-#{alone.id} details.notice-box.notice-box-strong.no-print[data-controller=notice][data-notice-key-value='group-#{alone.id}']", 1 do
      assert_select "summary.notice-toggle", text: /お知らせ/ do
        assert_select ".notice-count", text: "1件"
        assert_select ".notice-toggle-note", text: "気をつけることがあります"
      end
      # 開くと一覧(details の中)。今までの知らせのクラスも付いている
      assert_select ".notice-list li.notice-item.notice-item-strong.rest-warning", text: /人が足りないため、休憩0分の人がいます.*一人班1/
    end
    # 表の上に知らせをそのまま並べない
    assert_select "#rotation-board-#{alone.id} .header-card > .rest-warning", 0
  end

  test "控えめな知らせだけのときは、ボタンを目立たせない" do
    group_with("二人班", 2)

    get board_rotation_groups_url(view: "place")
    # この日全体の知らせ(休憩のいちばん少ない人・多い人)は、控えめな知らせ
    assert_select "details.notice-box[data-notice-key-value='board-place']", 1 do |box|
      assert_not box.first["class"].include?("notice-box-strong")
      assert_select ".notice-count", text: "1件"
      assert_select ".notice-toggle-note", 0
      assert_select "li.notice-item.rest-overview", text: /いちばん少ない人 \d+分.*いちばん多い人 \d+分/
    end
  end

  test "知らせが無い班には、お知らせのボタンを出さない" do
    pair = group_with("二人班", 2)

    get rotation_group_url(pair)
    assert_select "#rotation-board-#{pair.id} .notice-box", 0
    assert_select ".notice-box", 0
  end

  test "人ごとの表では、この日全体の知らせと班ごとの知らせを1つのお知らせにまとめる" do
    alone = group_with("一人班", 1)
    group_with("二人班", 2)

    get board_rotation_groups_url(view: "person")
    assert_select "details.notice-box.notice-box-strong[data-notice-key-value='board-person']", 1 do
      assert_select ".notice-count", text: "2件"
      assert_select "li.notice-item.rest-overview", text: /いちばん少ない人 0分/
      assert_select "#caution-#{alone.id}" do
        assert_select ".notice-section-title", text: "一人班"
        assert_select "li.notice-item.rest-warning", text: /人が足りないため、休憩0分の人がいます/
      end
    end
    assert_select ".notice-box", 1
  end
end
