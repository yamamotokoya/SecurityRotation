# 勤務を分けた現場(Site#split_shifts?。SiteShift の先頭)で、今の勤務(Current.site_shift)を決める。
# 配置の画面・時間割の画面・コマの操作・名札の入れ替えで使う(勤務のタブ)。
# 決め方: ?shift=勤務のID(タブを押したとき) → セッションに覚えた勤務(現場ごと) → いまの時刻の勤務(SiteShift.current_for)。
# 分けていない現場では何もしない(Current.site_shift は nil のまま。今までと同じ)。
# ローテーション・コマから勤務が分かる操作(コマの入れ替えなど)は、そのローテーションの勤務にそろえる(follow_group_shift)
module ShiftScoped
  extend ActiveSupport::Concern

  SESSION_KEY = :site_shift_ids

  included do
    before_action :set_site_shift
    helper_method :site_shifts
  end

  private

  # この現場の勤務(分けていない現場は空)
  def site_shifts
    return @site_shifts if defined?(@site_shifts)

    site = Current.site
    @site_shifts = site&.split_shifts? ? site.shift_list : []
  end

  def set_site_shift
    return if site_shifts.empty?

    shift = site_shifts.find { |s| s.id.to_s == params[:shift].to_s } if params[:shift].present?
    shift ||= site_shifts.find { |s| s.id == remembered_shift_ids[Current.site.id.to_s] }
    shift ||= site_shifts.find { |s| s.id == SiteShift.current_for(Current.site)&.id } || site_shifts.first
    use_site_shift(shift)
  end

  # ローテーションの写しを開いた・動かしたときは、その勤務にする(別のタブで勤務を切り替えたあとでも、押した表の勤務で動く)
  def follow_group_shift(group)
    return unless group&.site_shift_id && site_shifts.any?

    shift = site_shifts.find { |s| s.id == group.site_shift_id }
    use_site_shift(shift) if shift
  end

  def use_site_shift(shift)
    Current.site_shift = shift
    session[SESSION_KEY] = remembered_shift_ids.merge(Current.site.id.to_s => shift.id)
  end

  def remembered_shift_ids
    value = session[SESSION_KEY]
    value.is_a?(Hash) ? value.transform_keys(&:to_s) : {}
  end
end
