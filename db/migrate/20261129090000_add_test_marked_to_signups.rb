# 運営者が付ける「テスト」の印(運営者の申し込みの一覧。OperatorSignupsController)。
# 印を付けた会社・法人の申し込みは、数字の画面(Funnel)の数から外す。消さずに印だけなので、外せば戻る
class AddTestMarkedToSignups < ActiveRecord::Migration[8.1]
  def change
    add_column :organizations, :test_marked, :boolean, default: false, null: false
    add_column :corporate_applications, :test_marked, :boolean, default: false, null: false
  end
end
