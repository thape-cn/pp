require "application_system_test_case"
require "warden/test/helpers"

class Admin::SelfAssessmentRemindersTest < ApplicationSystemTestCase
  include Warden::Test::Helpers

  setup do
    Sidekiq.testing!(:fake)
    admin = users(:user_guochunzhong)
    admin.update!(preferred_language: "zh-CN")
    login_as admin, scope: :user
  end

  teardown do
    Warden.test_reset!
    SentSelfAssessmentRemindEmailJob.clear
    SentSelfAssessmentRemindWecomJob.clear
    Sidekiq.testing!(:disable)
  end

  test "each email upload queues a reminder with the complete clerk code" do
    evaluation = company_evaluations(:ce_one)
    visit admin_company_evaluation_user_capabilities_path(company_evaluation_id: evaluation.id, locale: "zh-CN")
    Tempfile.create(["reminders", ".xlsx"]) do |file|
      package = Axlsx::Package.new
      package.workbook.add_worksheet do |sheet|
        sheet.add_row ["USERNAME"]
        sheet.add_row ["001764"], types: [:string]
      end
      package.serialize(file.path)

      click_link "发送开始自评提醒"
      within "#coreuiModal" do
        attach_file "file", file.path
        click_button "上传文件"
      end
      assert_text "请上传 Excel 文件并选择邮件或企业微信"
      assert_empty SentSelfAssessmentRemindEmailJob.jobs
      assert_empty SentSelfAssessmentRemindWecomJob.jobs

      4.times do |i|
        click_link "发送开始自评提醒"
        within "#coreuiModal" do
          attach_file "file", file.path
          check "发送邮件"
          click_button "上传文件"
        end
        assert_no_selector "#coreuiModal form"
        assert_text "邮件 1 个，企业微信 0 个"
        assert_equal [[evaluation.id, "001764"]] * (i + 1), SentSelfAssessmentRemindEmailJob.jobs.pluck("args")
        assert_empty SentSelfAssessmentRemindWecomJob.jobs
      end
    end
  end
end
