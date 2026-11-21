require "test_helper"
require Rails.root.join("db/migrate/20261121090000_add_base_post_to_posts")

# 基本の配置場所の印と、その日の「必要」を決めた印を足すマイグレーション(ROADMAP 2-14)
class AddBasePostTest < ActiveSupport::TestCase
  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { AddBasePostToPosts.new.migrate(direction) }
    [ Post, WorkDay ].each(&:reset_column_information)
  end

  teardown { [ Post, WorkDay ].each(&:reset_column_information) }

  test "今ある配置場所には印を付けない。今日より前の日は決めた日、今日からあとの日はまだ決めていない日にする" do
    past = WorkDay.create!(date: Date.current - 1)
    today = WorkDay.create!(date: Date.current)
    migrate(:down)
    assert_not Post.column_names.include?("base_post")
    assert_not WorkDay.column_names.include?("posts_decided")

    migrate(:up)
    assert_not posts(:one).reload.base_post?
    assert past.reload.posts_decided?
    assert_not today.reload.posts_decided?
  end
end
