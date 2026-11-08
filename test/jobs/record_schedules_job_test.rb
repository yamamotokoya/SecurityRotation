require "test_helper"

class RecordSchedulesJobTest < ActiveJob::TestCase
  include RecordTestHelper

  setup do
    @date = Date.current - 1
    group = record_group("ジョブ班")
    record_slot(group, Staff.create!(name: "ジョブ太郎"), "10:00", "11:00", date: @date, type: :rest)
  end

  test "勤務が終わった日を全現場から書き写し、何度動いても二度は書き写さない" do
    travel_to(at_time(@date, "17:45")) do
      RecordSchedulesJob.perform_now
      RecordSchedulesJob.perform_now
    end

    assert_equal 1, ScheduleRecordDay.unscoped.where(site: sites(:one), work_date: @date).count
    assert_equal [ "ジョブ太郎" ], ScheduleRecord.unscoped.where(site: sites(:one), work_date: @date).pluck(:staff_name)
  end

  test "本番では15分ごとに動く" do
    config = YAML.load(ERB.new(Rails.root.join("config/recurring.yml").read).result)
    job = config.dig("production", "record_schedules")
    assert_equal "RecordSchedulesJob", job["class"]
    assert_equal "every 15 minutes", job["schedule"]
  end
end
