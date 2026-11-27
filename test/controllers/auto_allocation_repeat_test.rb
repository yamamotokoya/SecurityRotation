require "test_helper"

# 自動配置を何度押しても、同じ配置場所・同じ出勤・同じ方針なら、同じ人が同じ所に入り、同じ理由になる
# (休憩の偏りをそろえる当てはめ RestForecast.balance を含めて、画面に保存される中身で確かめる)
class AutoAllocationRepeatTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  def open_post(name, count, **attrs)
    Post.create!(name:, required_count: count, rotation_type: attrs.delete(:group) ? "multi_post" : "single_post", **attrs)
        .tap { |post| post.post_activations.create!(active_date: Date.current) }
  end

  def attend(name, days: 0, grade: nil)
    Staff.create!(name:, staff_type: "アルバイト", grade_override: grade).tap do |s|
      s.work_histories.create!(work_date: Date.current)
      days.times { |n| s.work_histories.create!(work_date: Date.current - 1 - n) }
    end
  end

  def saved
    work_day = WorkDay.find_by!(date: Date.current)
    work_day.attributes.slice("assignments", "unassigned_staff_ids", "assignment_notes", "standby_groups")
  end

  test "同じ条件で自動配置を繰り返しても、割り当て・待機・理由が同じになる" do
    RotationGroup.create!(name: "西園", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("12:00"), slot_duration_minutes: 30)
    open_post("正面ゲート", 2, group: true, rotation_group_code: "西園", important: true)
    open_post("駐車場", 1, group: true, rotation_group_code: "西園")
    open_post("救護所", 1).post_qualification_requirements.create!(qualification: Qualification.create!(name: "普通救命講習"), required_count: 1)
    open_post("ホール", 2, min_a_count: 1)
    open_post("通用口", 1)
    people = [ attend("山本", grade: "S"), attend("鈴木", grade: "A"), attend("田中", grade: "B"), attend("小川", grade: "B"),
               attend("佐藤"), attend("高橋"), attend("中村"), attend("大川", grade: "D"), attend("木村"), attend("林") ]
    people[4].qualifications << Qualification.find_by!(name: "普通救命講習")
    NgPair.create!(staff: people[1], ng_staff: people[2])

    %w[standard balanced_pair].each do |policy|
      post daily_plan_rotation_path, params: { policy: }
      first = saved
      assert first["assignments"].values.flatten.any?
      3.times do
        post daily_plan_rotation_path, params: { policy: }
        assert_equal first, saved, "#{policy}: もう一度押しても同じ"
      end
    end
  end

  test "自動配置は、配置場所・出勤者を登録の順(ID)で計算に渡す" do
    open_post("正門", 1)
    attend("出勤太郎")
    sql = []
    callback = ->(*, payload) { sql << payload[:sql] }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      post daily_plan_rotation_path, params: { policy: "standard" }
    end

    assert sql.any? { |q| q.match?(/FROM "staffs".*ORDER BY "staffs"\."id" ASC/m) }, "出勤者を ID 順で読む"
    assert sql.any? { |q| q.match?(/FROM "posts".*ORDER BY "posts"\."id" ASC/m) }, "配置場所を ID 順で読む"
  end
end
