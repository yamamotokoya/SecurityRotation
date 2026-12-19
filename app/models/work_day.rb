# 1日分の作業データ。配置の画面の割り当て結果(assignments)と、どのポストにも
# 割り当てられなかった待機メンバー(unassigned_staff_ids)、最後に選んだ方針を
# 日付ごとに保持する。
#
# assignments は { "ポストID(文字列)" => [スタッフID, ...] } の形式
# (以前 session[:assignments] に入れていたものと同じ形)。
#
# schedule_outdated: 時間割を作ったあとに、配置の画面で名札を動かした(か休憩回しの範囲を切り替えた)印。
# 時間割はまだ前の配置のまま(スタッフの共有リンクも前のまま)なので、配置の画面と時間割の画面の上で知らせ、
# 作り直しへ案内する。まとめて時間割を作り直す(［この配置で時間割を再作成する］・［配置から時間割まで作る］)と消える。
# 時間割の画面でマスを変えるのは時間割そのものを直すことなので、この印は付けない(2026-11-28)
#
# ■ 日の行と勤務の行(勤務を分けた現場。SiteShift の先頭)
# - 日の行(site_shift_id が空): 共有リンク(share_token)・必要を決めた印(posts_decided)・休憩回しの共有の記録(shared_relief)。
#   分けていない現場は、今までどおり日の行1つに全部を持つ
# - 勤務の行: その勤務の名札の配置(assignments など)・方針・「時間割が前の配置のまま」の印
# 今の勤務(Current.site_shift)の行だけを読む(勤務が決まっていなければ日の行)。WorkDay.for はその行、
# 日の行がほしいときは WorkDay.day_row
class WorkDay < ApplicationRecord
  include SiteScoped
  belongs_to :site_shift, optional: true
  default_scope { where(site_shift_id: Current.site_shift&.id) }
  validates :date, presence: true, uniqueness: { scope: %i[site_id site_shift_id] }
  validates :share_token, uniqueness: true, allow_nil: true

  # ★ 追加: 隊員向けの閲覧専用リンクのトークンを発行する。既に発行済みなら
  # 作り直すので、古いリンクは見られなくなる(誤って送った相手への公開を
  # 止めたいときの再発行に使う)。
  def issue_share_token!
    update!(share_token: SecureRandom.base58(24))
  end

  # 共有リンクのトークンから、その日を探す(どの現場のリンクでも開けるので、全現場から探す)。
  # 作り直した古いトークンや空のトークンでは見つからない
  def self.find_shared(token)
    unscoped.find_by(share_token: token.to_s) if token.present?
  end

  # 配置の画面の待機(休憩回し)の一覧に出す人。保存した待機メンバー(unassigned_staff_ids)に、配置したあとで
  # 出勤にした人(どこにも配置していない・待機にもいない人)を後ろに足す。時間割を作るときは出勤の人全員から
  # 余った人を休憩回しにするので、画面もそれに合わせる(作り手の声 2026-12-19。「全体で回す」の日に、あとから
  # 出勤にした人が休憩回しの一覧に出なかった。「ローテーションごと」の日は休憩の見込み(RestForecast)から出ていた)
  # attending_ids: その日(勤務)の出勤の人のID
  def standby_staff_ids(attending_ids)
    saved = unassigned_staff_ids.map(&:to_i)
    placed = assignments.values.flatten.map(&:to_i)
    saved + (attending_ids.map(&:to_i) - placed - saved)
  end

  # 消した配置場所・スタッフを、割り当て・配置理由・待機メンバーから取り除く
  def remove_ids!(post_ids: [], staff_ids: [])
    post_keys = post_ids.map(&:to_s)
    new_assignments = assignments.except(*post_keys).transform_values { |ids| Array(ids).map(&:to_i) - staff_ids }
    notes = assignment_notes.except(*post_keys).transform_values do |n|
      n.merge("reasons" => (n["reasons"] || {}).except(*staff_ids.map(&:to_s)))
    end
    unassigned = unassigned_staff_ids.map(&:to_i) - staff_ids
    standby = standby_groups.transform_values { |ids| Array(ids).map(&:to_i) - staff_ids }.reject { |_, ids| ids.empty? }
    return if new_assignments == assignments && notes == assignment_notes && unassigned == unassigned_staff_ids && standby == standby_groups

    update!(assignments: new_assignments, assignment_notes: notes, unassigned_staff_ids: unassigned, standby_groups: standby)
  end

  # その日の「必要」を決めた印を付ける(PostActivation の先頭の「基本の配置場所」)。
  # 配置場所を外したときは、配置場所の現場(site_id)で付ける
  # 同時にほかの画面が同じ日を作ったとき(一意の制約・一意の検証のどちらで当たっても)は、作られた方を読み直す
  # 印は日の行に付ける(勤務を分けた現場でも、必要は1日で決める)
  def self.mark_posts_decided!(date, site_id: Current.site&.id)
    day = begin
      unscoped.find_or_create_by!(site_id:, date:, site_shift_id: nil)
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
      unscoped.find_by(site_id:, date:, site_shift_id: nil) || raise
    end
    day.update_column(:posts_decided, true) unless day.posts_decided?
  end

  # ■ 済んだ日(見るだけの日。2026-11-27 作り手の決め)
  # 今日より前の日の配置・時間割・その日の配置場所の必要は、見るだけにして変えさせない
  # (記録・スタッフに配った時間割と食い違わないように)。出勤登録だけは付け忘れの直しのため、前の日も直せる。
  # 日付は日本時間の勤務日(work_date)。夜勤は始まった日の時間割なので(ShiftClock の先頭)、
  # 22:00〜翌6:00 の夜勤の日は、翌朝その夜勤が終わるまではまだ済んでいない。判定は:
  # - 今日・明日以降 … 済んでいない
  # - 昨日 … 夜勤がまだ続いていれば済んでいない。続いているかは、
  #   日をまたぐローテーションの終わりの時刻(RotationGroup.running_night_shift。メンバーだけでコマがまだ無い日も)と、
  #   その日のコマの終わりの時刻(設定を変えたあとでも、作ったコマのとおり)の遅い方で見る
  # - おととい以前 … 済んでいる(夜勤は最長24時間なので、おとといの分は今日には続かない)
  def self.closed?(date, now: Time.current)
    today = now.to_date
    return false if date >= today
    return true if date < today - 1

    return false if RotationGroup.running_night_shift(now)&.first == date

    # 勤務を分けた現場では、全部の勤務のコマで見る
    ScheduleSlot.unscoped.where(work_date: date, rotation_group_id: RotationGroup.across_shifts.select(:id))
                .none? { |slot| slot.real_range.end > now }
  end

  # 済んだ日の操作を断るときの一言(コントローラーの帯・JSON で同じ文を出す)
  def self.closed_message(date)
    "済んだ日（#{date.month}月#{date.day}日）の配置・時間割は変えられません。見るだけです。"
  end

  # 指定日の WorkDay を返す。無ければ空の状態で作成する。
  # 今の勤務(Current.site_shift)の行。勤務が決まっていなければ日の行
  def self.for(date)
    find_or_create_by!(date: date)
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  # 指定日の日の行。無ければ nil(作らない。画面で共有リンクがあるかを見るとき)
  def self.find_day_row(date) = unscope(where: :site_shift_id).find_by(date:, site_shift_id: nil)

  # 指定日の日の行(共有リンク・必要を決めた印・休憩回しの記録。先頭の「日の行と勤務の行」)。無ければ作る
  def self.day_row(date)
    unscope(where: :site_shift_id).find_or_create_by!(date:, site_shift_id: nil)
  rescue ActiveRecord::RecordNotUnique
    retry
  end
end
