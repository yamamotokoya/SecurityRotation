require "csv"
# 会社の名簿のスタッフ。働く現場ごとの記録(備考・評価の手入力)は SiteStaff に持つ。
#
# ■ スタッフの評価 S〜D(現場ごと。配置の任せ方はこれで決める)
#
#   S 班のリーダーを任せられる … 責任者が手で付ける
#   A 一人前                   … 自動: この現場での出勤日数が A の目安(既定 90日)以上
#   B 仕事にも慣れてきた       … 自動: B の目安(既定 30日)以上
#   C 新人                     … 自動: それ未満(初めは全員。社員かアルバイトかは関係ない)
#   D 要注意人物               … 責任者が手で付ける
#
# - 出勤日数は、この現場で実際に出勤した日数。その日より前の出勤だけを数える(当日は数えない)。
#   目安の日数は現場の設定(Site)。
# - 責任者は、どの評価にでも手動で固定できる(「自動」に戻すこともできる。site_staffs.grade_override)。
#   手動で固定した人は、出勤日数でもしばらく来ていなくても、自動では上げ下げしない。
# - 自動の人は、前の出勤から「下げる日数」(既定 90日)以上あいたら1段下げる(C より下はない)。
# - その日数以上あいて出勤した人には、手で付けた人も自動の人も「久しぶり」の札を出す。
# - 配置での扱い: D の人は「重要な配置場所」(Post#important。班単位の扱いを含む)に自動配置で入れない。
#   重要な配置場所には S → A → B → C の順に置く(StaffAllocator)。
# - 評価はスタッフ本人には見せない。責任者の画面だけに出し、共有ページ(s/:token)・メール・
#   書き出し(JSON など)には出さない。
#
# 以前の「慣れ度スコア」(社員は10点・最後の出勤の近さで1〜8点・スコア補正)はやめた。
# site_staffs.score_adjustment は引き継ぎのために残しているだけで、使わない。
class Staff < ApplicationRecord
  include OrganizationScoped
  # 勤務履歴とのリレーション。出勤は現場ごと。評価もその現場での出勤だけで決める。
  # 画面から名簿を消すときは destroy_from_roster! を使う(退職なら出勤の記録を控えつきで残す)。
  # dependent: :destroy で消えるのは、サンプルのスタッフを消すときなど destroy を直接呼んだときだけ
  has_many :work_histories, dependent: :destroy
  # このスタッフが働く現場と、その現場での備考・評価の手入力
  has_many :site_staffs, dependent: :destroy
  has_many :sites, through: :site_staffs

  # ★ 追加: 以下も外部キー制約があるのに関連が無く、スタッフ削除時に
  # ActiveRecord::InvalidForeignKey (FOREIGN KEY constraint failed) に
  # なっていた(Postモデルの rotation_group_posts と同じ原因)
  has_many :schedule_slots, dependent: :destroy
  has_many :rotation_group_staffs, dependent: :destroy
  has_many :rotation_groups, through: :rotation_group_staffs
  has_many :ng_pairs, dependent: :destroy
  has_many :ng_pairs_as_ng_staff, class_name: "NgPair", foreign_key: :ng_staff_id, dependent: :destroy
  has_many :schedule_overrides, dependent: :destroy
  # ★ 追加: 持っている資格
  has_many :staff_qualifications, dependent: :destroy
  has_many :qualifications, through: :staff_qualifications

  # 空文字はNULLとして扱う(DBのユニークインデックスは空文字同士を重複とみなすため)
  # 社員番号は全角で入れても半角にそろえて保存する(「１２３－４」→「123-4」)。
  # 長音「ー」やマイナス「−」で打ったハイフンも「-」にする。
  # find_by や where で探すときも同じ変換がかかるので、全角で探しても見つかる
  normalizes :employee_number, with: ->(value) {
    value.to_s.unicode_normalize(:nfkc).tr("‐‑‒–—―−ー", "-").strip.presence
  }, apply_to_nil: false

  # ふりがなはカタカナや半角で入れても、ひらがなにそろえて保存する(あいうえお順に並べるため)
  normalizes :name_kana, with: ->(value) {
    value.to_s.unicode_normalize(:nfkc).tr("ァ-ヶ", "ぁ-ゖ").gsub(/[[:space:]]+/, " ").strip.presence
  }, apply_to_nil: false
  # 区分(社員・アルバイト・派遣など。会社ごとに自由に書ける)は前後の空白を除き、全角スペースは半角にそろえる
  normalizes :staff_type, with: ->(value) { value.to_s.tr("　", " ").squish.presence }, apply_to_nil: false
  validates :name_kana, format: { with: /\A[ぁ-ゖー ]+\z/, message: "はひらがなかカタカナで入れてください" }, allow_nil: true

  # ★ 追加: 社員番号の重複登録を防止(CSV/写真取込は upsert_from_roster_row! で
  # 既存レコードを検索してから更新するため元々重複しないが、手動登録フォームや
  # 取込時の誤読による意図しない重複を防ぐための保険)
  validates :employee_number, uniqueness: { scope: :organization_id }, allow_nil: true
  # 名前・所属先の長さ(貼り付けの読み違いで長い文が入るのを防ぐ)。変えたときだけ見るので、前からの長い名前はそのまま残る
  validates :name, :branch_name, length: { maximum: 50 }, if: -> { will_save_change_to_name? || will_save_change_to_branch_name? }
  # 区分の長さ。変えたときだけ見るので、前からの値はそのまま残る
  validates :staff_type, length: { maximum: 20 }, if: :will_save_change_to_staff_type?
  validate { errors.add(:grade_override, "を選んでください") unless grade_override.nil? || GRADES.key?(grade_override) }

  # 新しく登録した人は、登録した現場のスタッフにする。備考・評価の手入力の変更もここで保存する
  after_save :save_site_record

  # 今の現場のスタッフ(会社の名簿のうち、この現場で働く人)
  scope :in_current_site, -> { where(id: SiteStaff.where(site_id: Current.site&.id).select(:staff_id)) }

  # 今の現場での記録(備考・評価の手入力)。この現場のスタッフでなければ nil
  def site_record
    return nil unless Current.site

    site_records.fetch(Current.site.id) do
      site_records[Current.site.id] =
        site_staffs.loaded? ? site_staffs.detect { |r| r.site_id == Current.site.id } : site_staffs.find_by(site_id: Current.site.id)
    end
  end

  def in_current_site? = site_record.present?

  # 会社の名簿にいる人を、今の現場のスタッフにする(応援隊員を別の現場から呼ぶとき)
  def join_current_site!
    site_staffs.find_or_create_by!(site: Current.site)
    site_records.delete(Current.site.id)
  end

  # 今の現場から外す。会社の名簿には残り、ほかの現場ではそのまま使える
  def leave_current_site!
    site_staffs.where(site: Current.site).destroy_all
    site_records.delete(Current.site.id)
  end

  def notes = site_record&.notes
  def notes=(value)
    writable_site_record.notes = value
  end

  # 責任者が手で付けた評価("S"〜"D")。nil なら出勤日数で自動
  def grade_override = site_record&.grade_override
  def grade_override=(value)
    writable_site_record.grade_override = value.presence
  end

  # 要注意人物(D)か。D は手で付けたときだけなので、出勤日数を数えなくても分かる
  def caution? = grade_override == "D"

  # 会社の名簿から消すときの理由。消す人(会社の管理者)が画面で必ずどちらかを選ぶ
  # - retired(退職した): 出勤の記録は控えを書いて残す(WorkHistory の先頭)。
  #   今日より後の日付の出勤は、実際には来ないので消す
  # - mistake(間違えて登録した): 出勤の記録もすべて消す(出勤の一覧 CSV にも出ない)
  ROSTER_REMOVAL_REASONS = %w[retired mistake].freeze

  # 会社の名簿から消す。コマ・出勤などは現場ごとに絞られているので、
  # 全現場の分を絞り込みなしで消してから消す。出勤の記録の扱いは理由(reason)で変わる
  def destroy_from_roster!(reason:, retired_on: Date.current)
    reason = reason.to_s
    raise ArgumentError, "名簿から消す理由が分かりません: #{reason}" unless ROSTER_REMOVAL_REASONS.include?(reason)

    transaction do
      # まだ記録になっていない日のコマを、消す前に記録へ先に残す(ScheduleRecordDay の先頭)
      ScheduleRecorder.preserve!(ScheduleSlot.unscoped.where(staff_id: id))
      [ ScheduleSlot, ScheduleOverride, RotationGroupStaff, SiteStaff ].each do |model|
        model.unscoped.where(staff_id: id).delete_all
      end
      histories = WorkHistory.unscoped.where(staff_id: id)
      if reason == "retired"
        histories.where("work_date > ?", retired_on).delete_all
        histories.update_all(staff_id: nil, staff_name: name, employee_number:, staff_type:, branch_name:,
                             retired_on:, updated_at: Time.current)
      else
        histories.delete_all
      end
      NgPair.unscoped.where(staff_id: id).or(NgPair.unscoped.where(ng_staff_id: id)).delete_all
      WorkDay.unscoped.find_each { |work_day| work_day.remove_ids!(staff_ids: [ id ]) }
      destroy!
    end
  end

  def reload(*)
    @site_records = nil
    super
  end

  # 評価と、その意味(高い順)
  GRADES = {
    "S" => "班のリーダーを任せられる",
    "A" => "一人前",
    "B" => "仕事にも慣れてきた",
    "C" => "新人",
    "D" => "要注意人物"
  }.freeze
  # 並べたり比べたりするときの高さ(D がいちばん低い)
  GRADE_RANKS = { "S" => 4, "A" => 3, "B" => 2, "C" => 1, "D" => 0 }.freeze

  # その日のスタッフの評価。
  # days: この現場での出勤日数、last_work: 前の出勤日(なければ nil)
  # manual: 責任者が手で付けた、dropped: しばらく来ていないので1段下げた
  # gap: 前の出勤から何日あいたか、returning: 下げる日数以上あいて久しぶりに来た
  Grade = Data.define(:letter, :days, :last_work, :manual, :dropped, :gap, :returning) do
    def meaning = GRADES.fetch(letter)
    def rank = GRADE_RANKS.fetch(letter)
    def a_or_above? = rank >= GRADE_RANKS["A"]
    def c? = letter == "C"
    def d? = letter == "D"
  end

  # 編集中の日付(Current.work_date、リクエスト外では今日)時点の評価。
  # 前日に翌日分を準備するときは、翌日時点で決める
  def today_grade
    grade_on(Current.work_date)
  end

  def grade_on(date)
    ScoreBook.new([ self ], date).grade(self)
  end

  # 評価の決め方(Staff#grade_on と、複数人をまとめて決める ScoreBook の両方から使う)。
  # days・last_work はその日より前の出勤だけで数える
  def self.grade_from(days:, last_work:, date:, override:, site:)
    gap = last_work && (date - last_work).to_i
    returning = gap.present? && gap >= site.grade_drop_gap_days
    return Grade.new(letter: override, days:, last_work:, manual: true, dropped: false, gap:, returning:) if GRADES.key?(override)

    letter =
      if days >= site.grade_a_days then "A"
      elsif days >= site.grade_b_days then "B"
      else "C"
      end
    dropped = returning && letter != "C"
    letter = { "A" => "B", "B" => "C" }.fetch(letter) if dropped
    Grade.new(letter:, days:, last_work:, manual: false, dropped:, gap:, returning:)
  end

  # ==============================================================================
  # TODO: 将来的にユーザー設定画面から「CSVヘッダーマッピング」を変更できるようにする
  # 例: 設定テーブルを作って { emp_num: "スタッフID", name: "氏名" } などを保存できるように改善
  # ==============================================================================

  # 取り込んだ人数と、無料プランの上限で出勤にできなかった人数
  ImportResult = Data.define(:count, :skipped)

  def self.import(file)
    return ImportResult.new(count: 0, skipped: 0) if file.nil?

    file_content = File.read(file.path)
    file_content = file_content.force_encoding("UTF-8").sub("\xEF\xBB\xBF", "")

    unless file_content.valid_encoding?
      file_content = File.read(file.path).encode("UTF-8", "Shift_JIS", invalid: :replace, undef: :replace, replace: '')
    end

    count = 0
    skipped = 0
    CSV.parse(file_content, headers: true) do |row|
      row_hash = row.to_h.transform_keys { |k| k&.to_s&.strip }

      emp_num = row_hash["社員番号"] || row_hash["社員コード"] || row_hash["employee_number"]
      name    = row_hash["氏名"] || row_hash["名前"] || row_hash["name"]
      name_kana = row_hash["ふりがな"] || row_hash["フリガナ"] || row_hash["よみがな"] || row_hash["name_kana"]
      # ★ 修正: 表記を「支社名」→「所属先」に変更。旧ヘッダーのCSVも
      # 引き続き取り込めるように「支社名」「支社」も後方互換で受け付ける
      branch  = row_hash["所属先"] || row_hash["支社名"] || row_hash["支社"] || row_hash["branch_name"]

      staff = upsert_from_roster_row!(employee_number: emp_num, name: name, branch_name: branch, name_kana:)
      count += 1 if staff
      skipped += 1 if staff&.attendance_skipped
    end

    ImportResult.new(count:, skipped:)
  end

  # 名簿の取り込みで、無料プランの上限のため出勤を付けなかったとき true
  attr_accessor :attendance_skipped

  # ★ 追加: 名簿（CSV／写真取込）の1行分をスタッフ台帳に反映し、本日の出勤登録も行う
  # employee_numberが空の行は取り込まない。
  # ただしエクセルからの貼り付け(without_number: true)は名前だけの名簿が多いので、
  # 社員番号が空でも名前があれば新しい人として登録する(同じ名前の人がいるかは確認画面で知らせる)。
  # attend: false なら名簿と現場に入れるだけで、出勤は付けない。
  # staff_type(区分)を渡すとその区分にする(既にいる人も変える)。渡さなければ、区分が空の人だけ
  # default_staff_type(それも空ならアルバイト)にする(既にいる人の区分は変えない)
  def self.upsert_from_roster_row!(employee_number:, name: nil, branch_name: nil, name_kana: nil, attend: true, without_number: false,
                                   staff_type: nil, default_staff_type: nil)
    if employee_number.blank?
      return nil unless without_number && name.present?

      staff = new
    else
      staff = find_or_initialize_by(employee_number: employee_number.to_s)
    end
    # 名前の無い人は新しく作らない(既にいる人の更新なら、名前はそのまま)
    return nil if staff.new_record? && name.blank?

    staff.name = name.to_s.strip if name.present?
    staff.branch_name = branch_name.to_s.strip if branch_name.present?
    staff.name_kana = name_kana if name_kana.present?
    if staff_type.present?
      staff.staff_type = staff_type
    elsif staff.staff_type.blank?
      staff.staff_type = default_staff_type.presence || "アルバイト"
    end
    staff.save!
    staff.join_current_site!
    return staff unless attend

    # プランの1日の上限に達していれば、名簿にだけ入れて出勤は付けない
    if staff.work_histories.exists?(work_date: Current.work_date) || AttendanceLimit.new.allows_adding?
      staff.work_histories.find_or_create_by!(work_date: Current.work_date)
    else
      staff.attendance_skipped = true
    end
    staff
  end

  # ★ 追加: 指定日に「出勤」登録されているスタッフだけを対象にする
  # (WorkHistoryが無いスタッフを含めてしまうと、自動配置では出勤者のみで
  # 構成したのに時間割生成では欠勤者まで混ざってしまう、という不整合が起きるため)
  def self.attending_on(date = Current.work_date)
    in_current_site.where(id: WorkHistory.where(work_date: date).select(:staff_id))
  end

  # ★ 追加: 本日出勤しているが、どのローテーショングループにも所属していない
  # スタッフ(削除されたポストの唯一の所属グループが消えた場合などに発生)。
  # 時間割画面の「未配属の出勤メンバー」欄に表示し、ドラッグ&ドロップで
  # 任意のグループへ加入させられるようにする。
  def self.attending_and_unassigned_on(date = Current.work_date)
    attending_on(date).where.not(id: RotationGroupStaff.where(work_date: date).select(:staff_id))
  end

  private

  def site_records = (@site_records ||= {})

  def writable_site_record
    site_record || (site_records[Current.site.id] = SiteStaff.new(site: Current.site))
  end

  def save_site_record
    return unless Current.site

    record = writable_site_record
    record.staff_id = id
    record.save! if record.new_record? || record.changed?
  end

  public

  # ★ 追加: 指定した他のスタッフとNG関係にあるかチェック
  def ng_with?(other_staff)
    return false if other_staff.nil?

    # どちらの向きで登録されていてもNGと判定
    NgPair.exists?(staff_id: id, ng_staff_id: other_staff.id) ||
      NgPair.exists?(staff_id: other_staff.id, ng_staff_id: id)
  end

end
