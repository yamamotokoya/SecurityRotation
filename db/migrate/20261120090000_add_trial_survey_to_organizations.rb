# 試用を「2週間＋アンケートで2週間延長」にする(Organization の先頭)。
# - trial_started_at: 申し込んだ日時。試用の終わる日(trial_ends_at)は延長で動くので、申し込んだ日は別に持つ。
#   今ある会社には「試用の終わる日 − 30日」(これまでの試用の日数)を入れる
# - trial_extended_at: アンケートに答えて試用を延ばした日時(1社1回)
# - plan_choice・plan_chosen_at: 試用のあとに「選ぶ画面」で選んだプラン(corporate・personal・free)と日時
# - plan_choice_shown_at: 「選ぶ画面」を初めて出した日時(全面で出すのは1回だけ)
class AddTrialSurveyToOrganizations < ActiveRecord::Migration[8.1]
  def up
    add_column :organizations, :trial_started_at, :datetime
    add_column :organizations, :trial_extended_at, :datetime
    add_column :organizations, :plan_choice, :string
    add_column :organizations, :plan_chosen_at, :datetime
    add_column :organizations, :plan_choice_shown_at, :datetime

    execute <<~SQL
      UPDATE organizations SET trial_started_at = datetime(trial_ends_at, '-30 days')
      WHERE trial_ends_at IS NOT NULL
    SQL
  end

  def down
    remove_column :organizations, :plan_choice_shown_at
    remove_column :organizations, :plan_chosen_at
    remove_column :organizations, :plan_choice
    remove_column :organizations, :trial_extended_at
    remove_column :organizations, :trial_started_at
  end
end
