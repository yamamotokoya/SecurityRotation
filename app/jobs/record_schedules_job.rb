# 勤務が終わった日の時間割を「記録」に書き写す(15分ごと。config/recurring.yml)。
# 全会社・全現場が対象。終わりを過ぎていて、まだ書き写していない日だけを書き写すので、
# 何度動いても同じ日を二度書き写さない(決まりは ScheduleRecordDay の先頭)
class RecordSchedulesJob < ApplicationJob
  queue_as :default

  def perform
    ScheduleRecorder.record_all!
  end
end
