require "test_helper"

class PostTest < ActiveSupport::TestCase
  test "rotation_group_code is cleared when rotation_type is not multi_post" do
    post = Post.create!(name: "東園巡回", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園エリア")

    post.update!(rotation_type: "single_post")
    assert_nil post.rotation_group_code

    post.update!(rotation_type: "multi_post", rotation_group_code: "東園エリア")
    post.update!(rotation_type: "fixed")
    assert_nil post.rotation_group_code
  end

  test "rotation_group_code is preserved while rotation_type stays multi_post" do
    post = Post.create!(name: "東園巡回", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園エリア")

    post.update!(min_a_count: 1)

    assert_equal "東園エリア", post.rotation_group_code
  end

  test "必要人数は新しく作るとき1名が入り、空や0では保存できない" do
    assert_equal 1, Post.new.required_count

    post = Post.new(name: "門", rotation_type: "single_post", required_count: "")
    assert_not post.valid?
    assert_includes post.errors[:base], "必要人数は1名以上で入れてください"

    post.required_count = 0
    assert_not post.valid?
  end

  test "配置場所名が空や空白だけでは保存できない" do
    post = Post.new(name: "  ", rotation_type: "single_post")
    assert_not post.valid?
    assert_includes post.errors.full_messages, "配置場所名を入力してください"
  end

  test "スタッフ向けの説明は500字まで保存でき、改行はそのまま残す" do
    post = Post.create!(name: "正門", required_count: 1, rotation_type: "single_post",
      staff_guide: "入口で入館証を確認。\r\n無線は2ch")
    assert_equal "入口で入館証を確認。\n無線は2ch", post.staff_guide

    post.staff_guide = "あ" * 500
    assert post.valid?

    post.staff_guide = "あ" * 501
    assert_not post.valid?
    assert_includes post.errors.full_messages, "スタッフ向けの説明は500字までにしてください"
  end

  test "スタッフ向けの説明は空でよく、空白だけなら空として扱う" do
    post = Post.create!(name: "正門", required_count: 1, rotation_type: "single_post", staff_guide: "  \n ")
    assert_nil post.staff_guide
  end

  test "負担度は1〜3の0.5刻みか、設定なし(空)だけを保存できる" do
    post = Post.new(name: "正門", required_count: 1, rotation_type: "single_post")
    [ nil, 1, 1.5, 2, 2.5, 3, "2.5" ].each do |value|
      post.burden = value
      assert post.valid?, "#{value.inspect} は保存できるはず"
    end
    [ 0, 0.5, 1.2, 3.5, 4 ].each do |value|
      post.burden = value
      assert_not post.valid?, "#{value.inspect} は保存できないはず"
      assert_includes post.errors.full_messages, "負担度は1〜3の0.5刻みで入れてください"
    end
  end

  test "負担度を設定していない配置場所は1(普通)として数え、2以上を負担度の高い配置場所とする" do
    post = Post.new(name: "正門", required_count: 1, rotation_type: "single_post")
    assert_equal 1, post.burden_value
    assert_not post.heavy_burden?

    post.burden = 1.5
    assert_not post.heavy_burden?
    post.burden = 2
    assert post.heavy_burden?
    post.burden = 3
    assert_equal 3, post.burden_value
    assert post.heavy_burden?
  end
end
