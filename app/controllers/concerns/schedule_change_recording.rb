# 時間割のコマを変える操作の前後で、その日の時間割を控えて比べ、変わったところを
# 変更の記録(ScheduleChangeLog)に残す。
#
#   record_schedule_changes(only: :swap) { "名札の入れ替え" }
#   record_schedule_changes(only: :generate_schedule, always: true) { "班「#{@rotation_group.name}」の時間割の作成" }
#
# ブロックは操作のあとに呼ぶので、before_action で読み込んだ班なども使える。
# always: true は時間割の作成・作り直し(顔ぶれが変わらなくても「作り直した」ことを残す)。
# ただし断られた(alert を出して何も変わっていない)ときは残さない。
# 控えや記録に失敗しても、操作そのものは止めない(記録だけ飛ばす)。
# どの日の時間割かは schedule_change_date(既定は編集中の日付)。
module ScheduleChangeRecording
  extend ActiveSupport::Concern

  class_methods do
    def record_schedule_changes(only:, always: false, &summary)
      around_action(only:) { |controller, action| controller.send(:record_schedule_change, summary, always, &action) }
    end
  end

  private

  def schedule_change_date = Current.work_date

  def record_schedule_change(summary, always)
    return yield unless Current.site && Current.user

    date = schedule_change_date
    before = safely { ScheduleSnapshot.capture(date) }
    yield
    return if before.nil? || response.server_error? || response.client_error?

    safely do
      after = ScheduleSnapshot.capture(date)
      refused = flash[:alert].present? && before == after
      unless refused
        ScheduleChangeLog.record!(date:, summary: instance_exec(&summary), before:, after:, user: Current.user, always:)
      end
    end
  end

  def safely
    yield
  rescue StandardError => e
    Rails.error.report(e, context: { site_id: Current.site&.id })
    nil
  end
end
