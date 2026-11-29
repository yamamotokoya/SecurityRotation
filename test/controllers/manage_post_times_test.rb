require "test_helper"

# 配置場所の登録・編集の一覧で、行ごとに時間を決める
# (交代ありの配置は必要な時間、交代なしの配置は休憩の時間。2026-11-28)
class ManagePostTimesTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @gate = Post.create!(name: "正面ゲート", rotation_type: "single_post")
    @room = Post.create!(name: "救護室", rotation_type: "fixed")
  end

  test "交代ありの配置には必要な時間、交代なしの配置には休憩の時間の欄を出す" do
    get manage_posts_url
    assert_response :success
    assert_select "##{ActionView::RecordIdentifier.dom_id(@gate)} form.manage-time" do
      assert_select "input[name='post[need_start]']"
      assert_select "input[name='post[break_start]']", count: 0
    end
    assert_select "##{ActionView::RecordIdentifier.dom_id(@room)} form.manage-time" do
      assert_select "input[name='post[break_start]']"
      assert_select "input[name='post[need_start]']", count: 0
    end
  end

  test "行で保存すると、時間が入り、知らせを出さずにその行へ戻る" do
    patch post_url(@gate), params: { inline: "1", return_to: manage_posts_path(anchor: "post_#{@gate.id}"),
                                     post: { need_start: "11:00", need_end: "14:00" } }
    assert_redirected_to manage_posts_path(anchor: "post_#{@gate.id}")
    assert_no_match "更新しました", flash[:notice].to_s
    assert_equal "11:00〜14:00", @gate.reload.need_label

    patch post_url(@room), params: { inline: "1", return_to: manage_posts_path(anchor: "post_#{@room.id}"),
                                     post: { break_start: "12:00", break_end: "13:00" } }
    assert_equal "12:00〜13:00", @room.reload.break_label

    patch post_url(@gate), params: { inline: "1", post: { need_start: "", need_end: "" } }
    assert @gate.reload.all_day?, "両方空にすると一日中に戻る"
  end
end
