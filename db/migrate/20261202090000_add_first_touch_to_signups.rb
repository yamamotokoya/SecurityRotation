# 申し込みの来た元(はじめて来たときの入口。FirstTouch の先頭)を、個人の申し込み(会社)と法人の申し込みに残す
class AddFirstTouchToSignups < ActiveRecord::Migration[8.1]
  def change
    add_column :organizations, :first_touch_source, :string
    add_column :organizations, :first_touch_page, :string
    add_column :corporate_applications, :first_touch_source, :string
    add_column :corporate_applications, :first_touch_page, :string
  end
end
