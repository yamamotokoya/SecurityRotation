# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_17_090000) do
  create_table "active_storage_attachments", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "record_id", null: false
    t.string "record_type", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.string "content_type"
    t.datetime "created_at", null: false
    t.string "filename", null: false
    t.string "key", null: false
    t.text "metadata"
    t.string "service_name", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "corporate_applications", force: :cascade do |t|
    t.string "billing_cycle", null: false
    t.string "company_name", null: false
    t.string "contact_name", null: false
    t.datetime "created_at", null: false
    t.string "current_account_email"
    t.string "daily_attendance"
    t.string "email_address", null: false
    t.string "first_touch_content"
    t.string "first_touch_page"
    t.string "first_touch_source"
    t.string "industry"
    t.text "message"
    t.string "office_name", null: false
    t.string "payment_method", null: false
    t.string "phone"
    t.boolean "test_marked", default: false, null: false
    t.datetime "updated_at", null: false
  end

  create_table "daily_page_visits", force: :cascade do |t|
    t.date "date", null: false
    t.string "page", null: false
    t.string "source", default: "", null: false
    t.string "utm_content", default: "", null: false
    t.string "utm_source", default: "", null: false
    t.integer "views", default: 0, null: false
    t.integer "visitors", default: 0, null: false
    t.index ["date", "page", "source", "utm_source", "utm_content"], name: "index_daily_page_visits_unique", unique: true
  end

  create_table "day_notes", force: :cascade do |t|
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.integer "site_id", null: false
    t.datetime "updated_at", null: false
    t.string "user_email"
    t.integer "user_id"
    t.date "work_date", null: false
    t.index ["site_id", "work_date"], name: "index_day_notes_on_site_id_and_work_date"
  end

  create_table "day_template_posts", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "day_template_id", null: false
    t.integer "post_id", null: false
    t.boolean "solo", default: false, null: false
    t.datetime "updated_at", null: false
    t.index ["day_template_id", "post_id"], name: "index_day_template_posts_on_day_template_id_and_post_id", unique: true
    t.index ["day_template_id"], name: "index_day_template_posts_on_day_template_id"
    t.index ["post_id"], name: "index_day_template_posts_on_post_id"
  end

  create_table "day_templates", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.boolean "sample", default: false, null: false
    t.integer "site_id", null: false
    t.datetime "updated_at", null: false
    t.index ["site_id", "name"], name: "index_day_templates_on_site_id_and_name", unique: true
    t.index ["site_id"], name: "index_day_templates_on_site_id"
  end

  create_table "feedbacks", force: :cascade do |t|
    t.text "body"
    t.boolean "contact_ok", default: false, null: false
    t.datetime "created_at", null: false
    t.string "daily_headcount"
    t.integer "days_since_signup"
    t.string "email_address", null: false
    t.string "next_plan"
    t.integer "organization_id", null: false
    t.string "plan_status", null: false
    t.boolean "publish_ok", default: false, null: false
    t.string "site_kind"
    t.string "time_saved"
    t.boolean "trial_extended", default: false, null: false
    t.datetime "updated_at", null: false
    t.integer "user_id"
    t.index ["created_at"], name: "index_feedbacks_on_created_at"
    t.index ["organization_id"], name: "index_feedbacks_on_organization_id"
    t.index ["user_id"], name: "index_feedbacks_on_user_id", unique: true
  end

  create_table "ng_pairs", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "ng_staff_id", null: false
    t.string "reason"
    t.integer "site_id", null: false
    t.integer "staff_id", null: false
    t.datetime "updated_at", null: false
    t.index ["ng_staff_id"], name: "index_ng_pairs_on_ng_staff_id"
    t.index ["site_id"], name: "index_ng_pairs_on_site_id"
    t.index ["staff_id"], name: "index_ng_pairs_on_staff_id"
  end

  create_table "organizations", force: :cascade do |t|
    t.datetime "cancel_at"
    t.boolean "cancel_at_period_end", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "current_period_end"
    t.datetime "demo_expires_at"
    t.string "first_touch_content"
    t.string "first_touch_page"
    t.string "first_touch_source"
    t.string "name", null: false
    t.string "plan", default: "personal", null: false
    t.string "plan_choice"
    t.datetime "plan_choice_shown_at"
    t.datetime "plan_chosen_at"
    t.boolean "show_share_footer", default: true, null: false
    t.string "signup_source"
    t.string "stripe_customer_id"
    t.string "stripe_subscription_id"
    t.string "subscription_status"
    t.boolean "test_marked", default: false, null: false
    t.datetime "trial_ends_at"
    t.datetime "trial_extended_at"
    t.datetime "trial_started_at"
    t.datetime "updated_at", null: false
    t.index ["demo_expires_at"], name: "index_organizations_on_demo_expires_at"
    t.index ["stripe_customer_id"], name: "index_organizations_on_stripe_customer_id", unique: true
    t.index ["stripe_subscription_id"], name: "index_organizations_on_stripe_subscription_id", unique: true
  end

  create_table "post_activations", force: :cascade do |t|
    t.date "active_date", null: false
    t.datetime "created_at", null: false
    t.integer "post_id", null: false
    t.boolean "solo", default: false, null: false
    t.datetime "updated_at", null: false
    t.index ["post_id", "active_date"], name: "index_post_activations_on_post_id_and_active_date", unique: true
    t.index ["post_id"], name: "index_post_activations_on_post_id"
  end

  create_table "post_qualification_requirements", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "post_id", null: false
    t.integer "qualification_id", null: false
    t.integer "required_count", default: 1, null: false
    t.datetime "updated_at", null: false
    t.index ["post_id", "qualification_id"], name: "index_post_qualification_requirements_on_post_and_qualification", unique: true
    t.index ["post_id"], name: "index_post_qualification_requirements_on_post_id"
    t.index ["qualification_id"], name: "index_post_qualification_requirements_on_qualification_id"
  end

  create_table "post_site_shifts", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "post_id", null: false
    t.integer "site_shift_id", null: false
    t.datetime "updated_at", null: false
    t.index ["post_id", "site_shift_id"], name: "index_post_site_shifts_on_post_id_and_site_shift_id", unique: true
    t.index ["site_shift_id"], name: "index_post_site_shifts_on_site_shift_id"
  end

  create_table "posts", force: :cascade do |t|
    t.boolean "base_post", default: false, null: false
    t.integer "break_end_minute"
    t.integer "break_start_minute"
    t.decimal "burden", precision: 2, scale: 1
    t.datetime "created_at", null: false
    t.boolean "exception_only", default: false, null: false
    t.boolean "important", default: false, null: false
    t.integer "min_a_count", default: 0, null: false
    t.integer "min_score"
    t.string "name"
    t.integer "need_end_minute"
    t.integer "need_start_minute"
    t.text "notes"
    t.integer "relief_rotation_group_id"
    t.integer "required_count"
    t.string "rotation_group_code"
    t.string "rotation_type"
    t.boolean "sample", default: false, null: false
    t.integer "site_id", null: false
    t.text "staff_guide"
    t.datetime "updated_at", null: false
    t.index ["relief_rotation_group_id"], name: "index_posts_on_relief_rotation_group_id"
    t.index ["site_id"], name: "index_posts_on_site_id"
  end

  create_table "qualifications", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.integer "organization_id", null: false
    t.boolean "sample", default: false, null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "name"], name: "index_qualifications_on_organization_id_and_name", unique: true
    t.index ["organization_id"], name: "index_qualifications_on_organization_id"
  end

  create_table "rotation_group_posts", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "post_id", null: false
    t.integer "rotation_group_id", null: false
    t.datetime "updated_at", null: false
    t.index ["post_id"], name: "index_rotation_group_posts_on_post_id"
    t.index ["rotation_group_id", "post_id"], name: "index_rotation_group_posts_on_rotation_group_id_and_post_id", unique: true
    t.index ["rotation_group_id"], name: "index_rotation_group_posts_on_rotation_group_id"
  end

  create_table "rotation_group_staffs", force: :cascade do |t|
    t.integer "arrival_minute"
    t.datetime "created_at", null: false
    t.integer "rotation_group_id", null: false
    t.integer "staff_id", null: false
    t.datetime "updated_at", null: false
    t.date "work_date", null: false
    t.index ["rotation_group_id", "staff_id", "work_date"], name: "index_rotation_group_staffs_on_group_staff_date", unique: true
    t.index ["rotation_group_id"], name: "index_rotation_group_staffs_on_rotation_group_id"
    t.index ["staff_id"], name: "index_rotation_group_staffs_on_staff_id"
  end

  create_table "rotation_group_time_rules", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.time "end_time"
    t.integer "rotation_group_id", null: false
    t.integer "slot_duration_minutes", null: false
    t.time "start_time", null: false
    t.boolean "until_full_rotation"
    t.datetime "updated_at", null: false
    t.index ["rotation_group_id"], name: "index_rotation_group_time_rules_on_rotation_group_id"
  end

  create_table "rotation_groups", force: :cascade do |t|
    t.boolean "base_rotation", default: false, null: false
    t.datetime "created_at", null: false
    t.time "end_time", default: "2000-01-01 17:00:00", null: false
    t.string "name", null: false
    t.text "rotation_sequence"
    t.integer "rotation_style", default: 0, null: false
    t.integer "rotation_type", default: 0, null: false
    t.integer "site_id", null: false
    t.integer "site_shift_id"
    t.integer "slot_duration_minutes", default: 30, null: false
    t.time "start_time", default: "2000-01-01 08:00:00", null: false
    t.datetime "updated_at", null: false
    t.index ["site_id"], name: "index_rotation_groups_on_site_id"
    t.index ["site_shift_id"], name: "index_rotation_groups_on_site_shift_id"
  end

  create_table "schedule_change_logs", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.json "details", default: [], null: false
    t.integer "details_omitted", default: 0, null: false
    t.integer "site_id", null: false
    t.string "summary", null: false
    t.datetime "updated_at", null: false
    t.string "user_email"
    t.integer "user_id"
    t.date "work_date", null: false
    t.index ["site_id", "work_date"], name: "index_schedule_change_logs_on_site_id_and_work_date"
  end

  create_table "schedule_overrides", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.boolean "fill_original"
    t.boolean "next_day", default: false, null: false
    t.integer "post_id"
    t.integer "rotation_group_id", null: false
    t.integer "slot_type", default: 0, null: false
    t.integer "staff_id", null: false
    t.time "start_time", null: false
    t.datetime "updated_at", null: false
    t.integer "vacated_post_id"
    t.date "work_date", null: false
    t.index ["post_id"], name: "index_schedule_overrides_on_post_id"
    t.index ["rotation_group_id", "staff_id", "work_date", "start_time"], name: "index_schedule_overrides_on_group_staff_date_time", unique: true
    t.index ["rotation_group_id"], name: "index_schedule_overrides_on_rotation_group_id"
    t.index ["staff_id"], name: "index_schedule_overrides_on_staff_id"
  end

  create_table "schedule_record_days", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "recorded_at", null: false
    t.integer "records_count", default: 0, null: false
    t.integer "site_id", null: false
    t.datetime "updated_at", null: false
    t.date "work_date", null: false
    t.index ["site_id", "work_date"], name: "index_schedule_record_days_on_site_id_and_work_date", unique: true
  end

  create_table "schedule_records", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.boolean "early", default: false, null: false
    t.string "employee_number"
    t.string "end_time", null: false
    t.string "group_name"
    t.string "post_name"
    t.integer "schedule_record_day_id"
    t.integer "site_id", null: false
    t.string "slot_type", null: false
    t.string "staff_name"
    t.string "start_time", null: false
    t.datetime "updated_at", null: false
    t.date "work_date", null: false
    t.index ["schedule_record_day_id"], name: "index_schedule_records_on_schedule_record_day_id"
    t.index ["site_id", "work_date"], name: "index_schedule_records_on_site_id_and_work_date"
  end

  create_table "schedule_slots", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "custom_title"
    t.time "end_time", null: false
    t.boolean "next_day", default: false, null: false
    t.integer "post_id"
    t.integer "rotation_group_id", null: false
    t.integer "slot_type", default: 0, null: false
    t.integer "staff_id", null: false
    t.time "start_time", null: false
    t.datetime "updated_at", null: false
    t.date "work_date", null: false
    t.index ["post_id"], name: "index_schedule_slots_on_post_id"
    t.index ["rotation_group_id", "work_date"], name: "index_schedule_slots_on_rotation_group_id_and_work_date"
    t.index ["rotation_group_id"], name: "index_schedule_slots_on_rotation_group_id"
    t.index ["staff_id"], name: "index_schedule_slots_on_staff_id"
  end

  create_table "sessions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "ip_address"
    t.datetime "updated_at", null: false
    t.string "user_agent"
    t.integer "user_id", null: false
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "site_memberships", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "site_id", null: false
    t.datetime "updated_at", null: false
    t.integer "user_id", null: false
    t.index ["site_id", "user_id"], name: "index_site_memberships_on_site_id_and_user_id", unique: true
    t.index ["site_id"], name: "index_site_memberships_on_site_id"
    t.index ["user_id"], name: "index_site_memberships_on_user_id"
  end

  create_table "site_shifts", force: :cascade do |t|
    t.boolean "auto_name", default: true, null: false
    t.datetime "created_at", null: false
    t.time "end_time", null: false
    t.string "name", null: false
    t.integer "position", default: 0, null: false
    t.integer "site_id", null: false
    t.time "start_time", null: false
    t.datetime "updated_at", null: false
    t.index ["site_id"], name: "index_site_shifts_on_site_id"
  end

  create_table "site_staffs", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "grade_override"
    t.text "notes"
    t.integer "score_adjustment"
    t.integer "site_id", null: false
    t.integer "staff_id", null: false
    t.datetime "updated_at", null: false
    t.index ["site_id", "staff_id"], name: "index_site_staffs_on_site_id_and_staff_id", unique: true
    t.index ["site_id"], name: "index_site_staffs_on_site_id"
    t.index ["staff_id"], name: "index_site_staffs_on_staff_id"
  end

  create_table "sites", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.time "end_time"
    t.integer "grade_a_days", default: 90, null: false
    t.integer "grade_b_days", default: 30, null: false
    t.integer "grade_drop_gap_days", default: 90, null: false
    t.string "name", null: false
    t.integer "organization_id", null: false
    t.text "rules_previous_text"
    t.text "rules_text"
    t.datetime "rules_updated_at"
    t.boolean "shared_relief", default: true, null: false
    t.boolean "staff_reports_enabled", default: false, null: false
    t.string "staff_sort", default: "name", null: false
    t.time "start_time"
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_sites_on_organization_id"
  end

  create_table "staff_qualifications", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "qualification_id", null: false
    t.integer "staff_id", null: false
    t.datetime "updated_at", null: false
    t.index ["qualification_id"], name: "index_staff_qualifications_on_qualification_id"
    t.index ["staff_id", "qualification_id"], name: "index_staff_qualifications_on_staff_id_and_qualification_id", unique: true
    t.index ["staff_id"], name: "index_staff_qualifications_on_staff_id"
  end

  create_table "staff_reports", force: :cascade do |t|
    t.text "body", null: false
    t.datetime "checked_at"
    t.string "checked_by_email"
    t.datetime "created_at", null: false
    t.string "ip_digest"
    t.string "reporter_name"
    t.integer "site_id", null: false
    t.datetime "updated_at", null: false
    t.date "work_date"
    t.index ["site_id", "created_at"], name: "index_staff_reports_on_site_id_and_created_at"
    t.index ["site_id", "ip_digest", "created_at"], name: "index_staff_reports_on_site_id_and_ip_digest_and_created_at"
  end

  create_table "staffs", force: :cascade do |t|
    t.string "branch_name"
    t.datetime "created_at", null: false
    t.string "employee_number"
    t.string "name"
    t.string "name_kana"
    t.integer "organization_id", null: false
    t.boolean "sample", default: false, null: false
    t.string "staff_type"
    t.datetime "updated_at", null: false
    t.index ["organization_id", "employee_number"], name: "index_staffs_on_organization_id_and_employee_number", unique: true
    t.index ["organization_id"], name: "index_staffs_on_organization_id"
  end

  create_table "trial_mail_deliveries", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "kind", null: false
    t.integer "organization_id", null: false
    t.datetime "sent_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "kind"], name: "index_trial_mail_deliveries_on_organization_id_and_kind", unique: true
  end

  create_table "trouble_report_comments", force: :cascade do |t|
    t.string "author_email", null: false
    t.string "author_role", null: false
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.integer "trouble_report_id", null: false
    t.datetime "updated_at", null: false
    t.integer "user_id"
    t.index ["trouble_report_id"], name: "index_trouble_report_comments_on_trouble_report_id"
    t.index ["user_id"], name: "index_trouble_report_comments_on_user_id"
  end

  create_table "trouble_reports", force: :cascade do |t|
    t.string "author_email", null: false
    t.string "author_role", null: false
    t.text "body", null: false
    t.string "category", null: false
    t.datetime "checked_at"
    t.string "checked_by_email"
    t.datetime "created_at", null: false
    t.string "location"
    t.datetime "occurred_at", null: false
    t.integer "site_id", null: false
    t.integer "staff_report_id"
    t.datetime "updated_at", null: false
    t.integer "user_id"
    t.index ["site_id", "created_at"], name: "index_trouble_reports_on_site_id_and_created_at"
    t.index ["staff_report_id"], name: "index_trouble_reports_on_staff_report_id"
    t.index ["user_id"], name: "index_trouble_reports_on_user_id"
  end

  create_table "users", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "email_address", null: false
    t.datetime "email_verified_at"
    t.datetime "feedback_dismissed_at"
    t.datetime "onboarding_dismissed_at"
    t.boolean "operator", default: false, null: false
    t.integer "organization_id", null: false
    t.string "password_digest", null: false
    t.string "role", default: "manager", null: false
    t.datetime "trial_mails_stopped_at"
    t.datetime "updated_at", null: false
    t.index ["email_address"], name: "index_users_on_email_address", unique: true
    t.index ["organization_id"], name: "index_users_on_organization_id"
  end

  create_table "work_days", force: :cascade do |t|
    t.json "assignment_notes", default: {}, null: false
    t.json "assignments", default: {}, null: false
    t.datetime "created_at", null: false
    t.date "date", null: false
    t.string "policy"
    t.boolean "posts_decided", default: false, null: false
    t.boolean "schedule_outdated", default: false, null: false
    t.string "share_token"
    t.json "shared_relief", default: {}, null: false
    t.integer "site_id", null: false
    t.integer "site_shift_id"
    t.json "standby_groups", default: {}, null: false
    t.json "unassigned_staff_ids", default: [], null: false
    t.datetime "updated_at", null: false
    t.index ["share_token"], name: "index_work_days_on_share_token", unique: true
    t.index ["site_id", "date", "site_shift_id"], name: "index_work_days_on_site_id_and_date_and_shift", unique: true, where: "site_shift_id IS NOT NULL"
    t.index ["site_id", "date"], name: "index_work_days_on_site_id_and_date_day_row", unique: true, where: "site_shift_id IS NULL"
    t.index ["site_id"], name: "index_work_days_on_site_id"
  end

  create_table "work_histories", force: :cascade do |t|
    t.string "branch_name"
    t.datetime "created_at", null: false
    t.string "employee_number"
    t.date "retired_on"
    t.integer "site_id", null: false
    t.integer "site_shift_id"
    t.integer "staff_id"
    t.string "staff_name"
    t.string "staff_type"
    t.datetime "updated_at", null: false
    t.date "work_date"
    t.index ["site_id", "staff_id", "work_date", "site_shift_id"], name: "index_work_histories_on_shift_day", unique: true, where: "site_shift_id IS NOT NULL"
    t.index ["site_id", "staff_id", "work_date"], name: "index_work_histories_on_day_without_shift", unique: true, where: "site_shift_id IS NULL AND staff_id IS NOT NULL"
    t.index ["site_id", "staff_id", "work_date"], name: "index_work_histories_on_site_id_and_staff_id_and_work_date"
    t.index ["site_id"], name: "index_work_histories_on_site_id"
    t.index ["site_shift_id"], name: "index_work_histories_on_site_shift_id"
    t.index ["staff_id"], name: "index_work_histories_on_staff_id"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "day_notes", "sites"
  add_foreign_key "day_template_posts", "day_templates"
  add_foreign_key "day_template_posts", "posts"
  add_foreign_key "day_templates", "sites"
  add_foreign_key "feedbacks", "organizations"
  add_foreign_key "feedbacks", "users", on_delete: :nullify
  add_foreign_key "ng_pairs", "sites"
  add_foreign_key "ng_pairs", "staffs"
  add_foreign_key "ng_pairs", "staffs", column: "ng_staff_id"
  add_foreign_key "post_activations", "posts"
  add_foreign_key "post_qualification_requirements", "posts"
  add_foreign_key "post_qualification_requirements", "qualifications"
  add_foreign_key "post_site_shifts", "posts", on_delete: :cascade
  add_foreign_key "post_site_shifts", "site_shifts", on_delete: :cascade
  add_foreign_key "posts", "rotation_groups", column: "relief_rotation_group_id", on_delete: :nullify
  add_foreign_key "posts", "sites"
  add_foreign_key "qualifications", "organizations"
  add_foreign_key "rotation_group_posts", "posts"
  add_foreign_key "rotation_group_posts", "rotation_groups"
  add_foreign_key "rotation_group_staffs", "rotation_groups"
  add_foreign_key "rotation_group_staffs", "staffs"
  add_foreign_key "rotation_group_time_rules", "rotation_groups"
  add_foreign_key "rotation_groups", "site_shifts"
  add_foreign_key "rotation_groups", "sites"
  add_foreign_key "schedule_change_logs", "sites"
  add_foreign_key "schedule_overrides", "posts"
  add_foreign_key "schedule_overrides", "rotation_groups"
  add_foreign_key "schedule_overrides", "staffs"
  add_foreign_key "schedule_record_days", "sites"
  add_foreign_key "schedule_records", "schedule_record_days"
  add_foreign_key "schedule_records", "sites"
  add_foreign_key "schedule_slots", "posts"
  add_foreign_key "schedule_slots", "rotation_groups"
  add_foreign_key "schedule_slots", "staffs"
  add_foreign_key "sessions", "users"
  add_foreign_key "site_memberships", "sites"
  add_foreign_key "site_memberships", "users"
  add_foreign_key "site_shifts", "sites"
  add_foreign_key "site_staffs", "sites"
  add_foreign_key "site_staffs", "staffs"
  add_foreign_key "sites", "organizations"
  add_foreign_key "staff_qualifications", "qualifications"
  add_foreign_key "staff_qualifications", "staffs"
  add_foreign_key "staff_reports", "sites"
  add_foreign_key "staffs", "organizations"
  add_foreign_key "trial_mail_deliveries", "organizations"
  add_foreign_key "trouble_report_comments", "trouble_reports", on_delete: :cascade
  add_foreign_key "trouble_report_comments", "users", on_delete: :nullify
  add_foreign_key "trouble_reports", "sites"
  add_foreign_key "trouble_reports", "staff_reports", on_delete: :nullify
  add_foreign_key "trouble_reports", "users", on_delete: :nullify
  add_foreign_key "users", "organizations"
  add_foreign_key "work_days", "site_shifts"
  add_foreign_key "work_days", "sites"
  add_foreign_key "work_histories", "site_shifts", on_delete: :nullify
  add_foreign_key "work_histories", "sites"
  add_foreign_key "work_histories", "staffs"
end
