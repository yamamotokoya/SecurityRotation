# 出勤の記録(1行 = ある現場で、ある人が、ある日に出勤した)。現場ごと(SiteScoped)。
#
# ■ 名簿から消した人(退職した人)の出勤の記録
# スタッフを会社の名簿から「退職した」として消しても(Staff#destroy_from_roster! の reason: "retired")、
# その日までの出勤の記録は消さない。「間違えて登録した」として消したときは出勤の記録もすべて消す。
# 月末に給与担当へ渡す「出勤の一覧」CSV から、月の途中で辞めた人の出勤日が抜けないようにするため。
# - 消すときに、その人の社員番号・氏名・区分・所属先の控え(employee_number・staff_name・
#   staff_type・branch_name)と、名簿から消した日(retired_on)を書き、staff_id を空にする
# - 名簿から消した日より後の日付の出勤(前日に準備した翌日の出勤など)は、実際には来ないので消す
# - staff_id が空の行は、どのスタッフの出勤にも数えない(出勤の切り替え・出勤人数の上限・
#   評価の出勤日数・自動配置は staff_id で引くので、自然に入らない)。
#   同じ社員番号で名簿に入れ直しても別の人として扱い、前の出勤日数は引き継がない
# - 出勤の一覧 CSV では「退職」として出す(RecordCsv の先頭)
# - 名簿にいる人の行は、控えの列を空のままにする(名前などはスタッフ台帳から引く)
#
# ■ 勤務(site_shift_id。勤務を分けた現場だけ。SiteShift の先頭)
# 出勤は勤務ごとに1行(同じ人・同じ日・同じ勤務は1行だけ。Staff#attend_on!)。同じ人が同じ日に2つの勤務に入ってよい。
# 勤務の無い行は、分けていない現場の出勤(今までどおり)と、分ける前・勤務を消したあとに残った出勤。
# 勤務を消すと勤務を空にして残す(同じ人・同じ日のほかの出勤があれば、その行は消す。SiteShift.release_histories!)。
# 出勤の人数の上限・評価の日数は、人と日で数える(同じ人の同じ日の行がいくつあっても1人・1日。AttendanceLimit・ScoreBook)
class WorkHistory < ApplicationRecord
  include SiteScoped
  # 名簿から消した人の行は staff_id が空
  belongs_to :staff, optional: true
  belongs_to :site_shift, optional: true

  scope :retired, -> { where(staff_id: nil) }

  # ■ 前の日と同じ人を出勤にする(StaffsController#attend_previous。2026-12-11)
  # 「前の日」は、その日より前で、いちばん近い出勤のあった日(休みの日をはさんでもよい)。
  # 今の現場の名簿にいる人の出勤だけで見る(名簿から消した人の行・ほかの現場へ移った人は見ない)
  def self.last_date_before(date)
    where(work_date: ...date, staff_id: Staff.in_current_site.select(:id)).maximum(:work_date)
  end
end
