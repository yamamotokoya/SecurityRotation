class AddOnboardingAndSampleFlags < ActiveRecord::Migration[8.1]
  def change
    # はじめにやることのチェックリストを、ユーザーが非表示にした日時
    add_column :users, :onboarding_dismissed_at, :datetime

    # 「サンプルデータを入れる」で作ったデータの印(まとめて消すときに使う)
    %i[posts staffs qualifications day_templates].each do |table|
      add_column table, :sample, :boolean, default: false, null: false
    end
  end
end
