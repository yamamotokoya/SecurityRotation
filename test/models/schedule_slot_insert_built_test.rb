require "test_helper"

# 時間割のコマをまとめて書く(ScheduleSlot.insert_built!)と、1件ずつ create! したときと同じ行になる
class ScheduleSlotInsertBuiltTest < ActiveSupport::TestCase
  setup do
    @date = Date.current + 200
    @group = RotationGroup.create!(name: "まとめ書き検証", rotation_type: "single_post", start_time: Time.zone.parse("22:00"),
                                   end_time: Time.zone.parse("06:00"), slot_duration_minutes: 60)
    @post = Post.create!(name: "まとめ書きの門", rotation_type: "single_post")
    @staffs = 2.times.map { |i| Staff.create!(name: "まとめ#{i}") }
  end

  # 夜勤の翌日のコマ・休憩(配置場所なし)・待機・時刻の型の違う値(文字・Time.zone)を含める
  def attribute_list
    [
      { rotation_group: @group, work_date: @date, staff: @staffs[0], post: @post, start_time: Time.zone.parse("22:00"),
        end_time: Time.zone.parse("23:00"), next_day: false, slot_type: :duty },
      { rotation_group: @group, work_date: @date, staff: @staffs[1], post: nil, start_time: ShiftClock.slot_time(26 * 60),
        end_time: ShiftClock.slot_time(27 * 60), next_day: ShiftClock.next_day?(ShiftClock.slot_time(26 * 60)), slot_type: :rest },
      { rotation_group: @group, work_date: @date, staff: @staffs[1], post: nil, start_time: "23:00", end_time: "00:00",
        next_day: false, slot_type: :standby },
      { rotation_group: @group, staff: @staffs[0], post: @post, start_time: Time.zone.parse("05:00"), end_time: Time.zone.parse("06:00"),
        next_day: true, slot_type: :duty } # 日付なし(既定は編集中の日付)
    ]
  end

  def rows(scope)
    scope.order(:id).map { |slot| slot.attributes.except("id", "created_at", "updated_at").merge("start_label" => slot.start_label, "end_label" => slot.end_label) }
  end

  test "まとめて書いた行は、1件ずつ create! した行と同じ値になる(作った時刻・直した時刻も入る)" do
    Current.work_date = @date
    attribute_list.each { |attrs| ScheduleSlot.create!(attrs) }
    created = rows(ScheduleSlot.where(rotation_group: @group))
    ScheduleSlot.where(rotation_group: @group).delete_all

    started = Time.current
    ScheduleSlot.insert_built!(attribute_list)
    inserted = ScheduleSlot.where(rotation_group: @group).order(:id).to_a

    assert_equal created, rows(ScheduleSlot.where(rotation_group: @group))
    assert_includes created.map { |row| row["start_label"] }, "翌02:00", "前提: 翌日のコマを含む"
    inserted.each do |slot|
      assert_in_delta started, slot.created_at, 5
      assert_equal slot.created_at, slot.updated_at
    end
  end

  test "時刻が無いなど検証に通らないコマがあれば、1件も書かない" do
    list = attribute_list
    list.last[:start_time] = nil
    assert_raises(ActiveRecord::RecordInvalid) { ScheduleSlot.insert_built!(list) }
    assert_not ScheduleSlot.where(rotation_group: @group).exists?
  end

  test "ほかの現場の班・ほかの会社のスタッフのコマは書かない" do
    other_group = Current.set(site: sites(:two)) { RotationGroup.create!(name: "現場2の班") }
    other_staff = Current.set(site: sites(:other)) { Staff.create!(name: "別会社の人") }

    assert_raises(ActiveRecord::RecordNotFound) { ScheduleSlot.insert_built!([ attribute_list.first.merge(rotation_group: other_group) ]) }
    assert_raises(ActiveRecord::RecordNotFound) { ScheduleSlot.insert_built!([ attribute_list.first.merge(staff: other_staff) ]) }
    assert_not ScheduleSlot.unscoped.where(rotation_group: other_group).exists?
    assert_not ScheduleSlot.unscoped.where(staff: other_staff).exists?
  end
end
