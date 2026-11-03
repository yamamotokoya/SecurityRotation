# スタッフ一覧の絞り込み。所属先・名前・社員番号を組み合わせて、すべてに当てはまる人を出す
class StaffListFilter
  attr_reader :branch, :name, :number

  def initialize(staffs, params)
    @staffs = staffs.to_a
    @branch = params[:branch].presence
    @name = params[:name].to_s.strip.presence
    @number = params[:number].to_s.strip.presence
  end

  def active? = [ branch, name, number ].any?

  def filtered
    @staffs.select do |staff|
      (branch.nil? || staff.branch_name == branch) &&
        (name.nil? || name_matches?(staff)) &&
        (number.nil? || staff.employee_number.to_s.include?(Staff.normalize_value_for(:employee_number, number).to_s))
    end
  end

  # この現場のスタッフの所属先(選択肢用)
  def branch_options
    @staffs.filter_map { |staff| staff.branch_name.presence }.uniq.sort
  end

  private

  # 氏名とふりがなのどちらかに含まれていれば当てはまる。
  # 空白の有無・全角半角・カタカナとひらがなの違いは無視する
  def name_matches?(staff)
    query = fold(name)
    fold(staff.name).include?(query) || fold(staff.name_kana).include?(query)
  end

  def fold(value)
    value.to_s.unicode_normalize(:nfkc).tr("ァ-ヶ", "ぁ-ゖ").gsub(/[[:space:]]/, "").downcase
  end
end
