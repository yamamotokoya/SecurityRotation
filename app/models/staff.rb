require "csv"
class Staff < ApplicationRecord
  include OrganizationScoped
  # 勤務履歴とのリレーション（スタッフが削除されたら勤務履歴も消える設定）
  # 出勤は現場ごと。慣れ度スコアもその現場での出勤だけで計算する
  has_many :work_histories, dependent: :destroy
  # このスタッフが働く現場と、その現場での備考・スコア補正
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
  validates :name_kana, format: { with: /\A[ぁ-ゖー ]+\z/, message: "はひらがなかカタカナで入れてください" }, allow_nil: true

  # ★ 追加: 社員番号の重複登録を防止(CSV/写真取込は upsert_from_roster_row! で
  # 既存レコードを検索してから更新するため元々重複しないが、手動登録フォームや
  # 取込時の誤読による意図しない重複を防ぐための保険)
  validates :employee_number, uniqueness: { scope: :organization_id }, allow_nil: true

  # 新しく登録した人は、登録した現場のスタッフにする。備考・スコア補正の変更もここで保存する
  after_save :save_site_record

  # 今の現場のスタッフ(会社の名簿のうち、この現場で働く人)
  scope :in_current_site, -> { where(id: SiteStaff.where(site_id: Current.site&.id).select(:staff_id)) }

  # 今の現場での記録(備考・スコア補正)。この現場のスタッフでなければ nil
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
  def score_adjustment = site_record&.score_adjustment
  def notes=(value)
    writable_site_record.notes = value
  end

  def score_adjustment=(value)
    writable_site_record.score_adjustment = value
  end

  # 会社の名簿から消す。コマ・出勤などは現場ごとに絞られているので、
  # 全現場の分を絞り込みなしで消してから消す
  def destroy_from_roster!
    transaction do
      [ ScheduleSlot, ScheduleOverride, RotationGroupStaff, WorkHistory, SiteStaff ].each do |model|
        model.unscoped.where(staff_id: id).delete_all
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

  # ★ 修正: 編集中の日付(Current.work_date、リクエスト外では今日)時点の
  # 「慣れ度スコア」。前日に翌日分を準備するときは、翌日時点で計算する。
  def today_score
    score_on(Current.work_date)
  end

  # 指定日時点の「慣れ度スコア」を計算するメソッド
  def score_on(date)
    last_work = staff_type == "社員" ? nil : work_histories.where("work_date < ?", date).maximum(:work_date)
    self.class.score_from(staff_type:, last_work:, date:, adjustment: score_adjustment)
  end

  # 慣れ度スコアの計算式(Staff#score_on と、複数人をまとめて計算する
  # ScoreBook の両方から使う)。last_work はその日より前の最新出勤日
  def self.score_from(staff_type:, last_work:, date:, adjustment:)
    # 1. 社員の場合は無条件で 10点
    base_score = if staff_type == "社員"
                   10
                 else
                   # アルバイトメンバーの場合：過去の最新出勤日で決める
                   if last_work.nil?
                     1 # 履歴がない（初日）
                   elsif last_work >= date - 7
                     8 # 直近7日以内に勤務あり
                   elsif last_work >= date - 30
                     5 # 直近30日以内に勤務あり
                   elsif last_work >= date - 180
                     3 # 半年以内に勤務あり
                   else
                     1 # 半年以上ぶり
                   end
                 end

    # 2. 自動計算スコア ＋ 手動補正点（nilの場合は0とする）
    base_score + (adjustment || 0)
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
  # employee_numberが空の行は取り込まない
  def self.upsert_from_roster_row!(employee_number:, name: nil, branch_name: nil, name_kana: nil)
    return nil if employee_number.blank?

    staff = find_or_initialize_by(employee_number: employee_number.to_s)
    staff.name = name.to_s.strip if name.present?
    staff.branch_name = branch_name.to_s.strip if branch_name.present?
    staff.name_kana = name_kana if name_kana.present?
    staff.staff_type = "アルバイト" if staff.staff_type.blank?
    staff.save!
    staff.join_current_site!

    # 無料プランで1日の上限に達していれば、名簿にだけ入れて出勤は付けない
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
