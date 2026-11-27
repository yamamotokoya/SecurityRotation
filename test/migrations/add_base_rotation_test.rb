require "test_helper"
require Rails.root.join("db/migrate/20261127090000_add_base_rotation_to_rotation_groups")

# 基本のローテーションの印を足すマイグレーション(ROADMAP 2-14 の1)
class AddBaseRotationTest < ActiveSupport::TestCase
  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { AddBaseRotationToRotationGroups.new.migrate(direction) }
    RotationGroup.reset_column_information
  end

  teardown { RotationGroup.reset_column_information }

  test "今あるローテーションには印を付けない。戻すと印の列がなくなる" do
    group = RotationGroup.create!(name: "検証の門・受付", rotation_type: "multi_post")
    migrate(:down)
    assert_not RotationGroup.column_names.include?("base_rotation")

    migrate(:up)
    assert_not group.reload.base_rotation?
  end
end
