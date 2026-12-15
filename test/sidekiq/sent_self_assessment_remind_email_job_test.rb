require "test_helper"

class SentSelfAssessmentRemindEmailJobTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper

  setup do
    @form = evaluation_user_capabilities(:euc_two)
    @user = @form.user
    @user.update!(is_active: true)
    @job = SentSelfAssessmentRemindEmailJob.new
    @evaluation_id = @form.company_evaluation_template.company_evaluation_id
  end

  test "each request sends another email while the form is initial" do
    4.times do
      assert_emails 1 do
        @job.perform(@evaluation_id, @user.clerk_code)
      end
      assert_equal [@user.email], ActionMailer::Base.deliveries.last.to
    end

    @form.update_column(:form_status, "self_assessment_done")
    assert_no_emails { @job.perform(@evaluation_id, @user.clerk_code) }
  end

  test "inactive users do not receive reminders" do
    @user.update!(is_active: false)
    assert_no_emails { @job.perform(@evaluation_id, @user.clerk_code) }
  end
end
