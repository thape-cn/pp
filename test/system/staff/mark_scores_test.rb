require "application_system_test_case"
require "warden/test/helpers"

class Staff::MarkScoresTest < ApplicationSystemTestCase
  include Warden::Test::Helpers

  setup do
    @manager = users(:user_pptest3)
    @evaluation = evaluation_user_capabilities(:euc_pp8)
    login_as @manager, scope: :user
  end

  teardown do
    Warden.test_reset!
  end

  test "manager changes an employee score and saves it" do
    visit_mark_scores

    within "#staff-mark" do
      employee_row = find("tbody tr", text: @evaluation.user.chinese_name)
      employee_row.find("select[id$='-work_quality']").select("符合标准")

      click_button "保存"
      assert_selector "select[id$='-work_quality'] option:checked", text: "符合标准"
    end

    assert_text "保存成功"
    assert_equal 3, @evaluation.reload.work_quality
  end

  test "manager sorts employees and saves an expanded comment row" do
    visit_mark_scores

    within "#staff-mark" do
      initial_names = employee_names
      find("th", text: "姓名").click
      assert_selector "th", text: "姓名 🔼"
      assert_not_equal initial_names, employee_names

      ascending_names = employee_names
      find("th", text: "姓名").click
      assert_selector "th", text: "姓名 🔽"
      assert_equal ascending_names.reverse, employee_names

      employee_row = find("tbody tr", text: @evaluation.user.chinese_name)
      employee_row.all("td")[1].find("span").click
      assert_field "manager_overall_output", with: @evaluation.manager_overall_output
      # Reorder while the comment is open; it must move with its employee.
      2.times do
        find("th", text: "姓名").click
        employee_row = find("tbody > tr", text: @evaluation.user.chinese_name)
        comment_row = employee_row.find(:xpath, "following-sibling::tr[1]")
        within comment_row do
          assert_field "manager_overall_output", with: @evaluation.manager_overall_output
        end
        assert_equal all("thead th").length.to_s, comment_row.find("td")["colspan"]
      end
      fill_in "manager_overall_output", with: "Updated manager output after sorting"
      click_button "保存评论并关闭"
      assert_no_selector "textarea#manager_overall_output"
    end

    assert_equal "Updated manager output after sorting", @evaluation.reload.manager_overall_output
  end

  test "numeric and raw total sorting keep edits attached to the employee" do
    @evaluation.update!(work_quality: 5, work_load: 5, work_attitude: 5)
    other = evaluation_user_capabilities(:euc_pp4)
    other.update!(work_quality: 1, work_load: 3, work_attitude: 1)
    company_evaluation_templates(:ect_staff).update!(work_load_metric: "grading_9_metric")
    @evaluation.update!(work_load: 4)
    assert_equal 4.5, @evaluation.raw_total_evaluation_score
    assert_equal 2.0, other.raw_total_evaluation_score
    visit_mark_scores

    headers = JSON.parse(find("#staff-mark")["data-header"])
    within "#staff-mark" do
      %w[work_quality raw_total_evaluation_score_raw].each do |accessor|
        index = headers.index { |header| header["accessor"] == accessor } + 5
        all("thead th")[index].click
        assert_selector "thead th[aria-sort='ascending']"
        names = employee_names
        assert_operator names.index(other.user.chinese_name), :<, names.index(@evaluation.user.chinese_name)
        all("thead th")[index].click
        assert_selector "thead th[aria-sort='descending']"
        names = employee_names
        assert_operator names.index(@evaluation.user.chinese_name), :<, names.index(other.user.chinese_name)
      end

      employee_row = find("tbody tr", text: @evaluation.user.chinese_name)
      employee_row.find("select[id$='-work_quality']").select("符合标准")
      2.times do
        find("tbody tr", text: @evaluation.user.chinese_name).all("td")[1].find("span").click
        assert_field "manager_overall_output"
        find("tbody tr", text: @evaluation.user.chinese_name).all("td")[1].find("span").click
        assert_no_selector "textarea#manager_overall_output"
      end
      click_button "保存", exact: true
    end
    assert_text "保存成功"
    assert_equal 3, @evaluation.reload.work_quality
    assert_equal 1, other.reload.work_quality
    within "#staff-mark" do
      total_index = headers.index { |header| header["accessor"] == "raw_total_evaluation_score_raw" } + 5
      row = find("tbody tr", text: @evaluation.user.chinese_name)
      assert_equal @evaluation.raw_total_evaluation_score.round(2).to_s.delete_suffix(".0"), row.all("td")[total_index].text
    end
    visit_mark_scores
    within "#staff-mark" do
      assert_selector "tbody tr", text: @evaluation.user.chinese_name
      assert_equal "3", find("tbody tr", text: @evaluation.user.chinese_name).find("select[id$='-work_quality']").value
    end
  end

  test "confirmation requires saving and displays incomplete score feedback" do
    visit_mark_scores
    within "#staff-mark" do
      assert_button "确定并提交", disabled: true
      click_button "保存", exact: true
      assert_button "确定并提交", disabled: false
      find("tbody tr", text: @evaluation.user.chinese_name).find("select[id$='-work_quality']").select("符合标准")
      assert_button "确定并提交", disabled: true
      click_button "保存", exact: true
      assert_button "确定并提交", disabled: false
      click_button "确定并提交"
    end
    within "#coreuiModal" do
      assert_selector ".modal-title", text: I18n.t("evaluation.reject_title", locale: "zh-CN")
      assert_no_button "提交", exact: true
      assert_text @evaluation.user.chinese_name
    end
    assert_equal "self_assessment_done", @evaluation.reload.form_status
  end

  test "manager scoring columns follow the managed project profit reference" do
    performance = job_role_evaluation_performances(:jrep_supervisor_high_managedproject_profit)
    performance.destroy!
    scores = {
      "p_workload_manager" => "工作量评分",
      "p_workquality_manager" => "项目过程管控质量评分",
      "p_customer" => "客户满意度评分"
    }
    scores.to_a.reverse_each do |accessor, label|
      performance.dup.update!(en_name: accessor, obj_name: label, import_guid: accessor)
    end
    performance.dup.save!

    visit_mark_scores
    assert_manager_scores_follow(performance, scores)
  end

  test "manager scoring columns follow the last reference when project profit is absent" do
    evaluation_user_capabilities(:euc_pp1).update!(form_status: "manager_scored")
    hours = job_role_evaluation_performances(:jrep_supervisor_mid_individual_hours)
    scores = {
      "p_workload_manager" => "工作量评分",
      "p_workefficiency_manager" => "工作效率评分",
      "p_customer" => "客户满意度评分"
    }
    scores.each do |accessor, label|
      hours.dup.update!(en_name: accessor, obj_name: label, import_guid: accessor)
    end
    tracked_labor = hours.dup
    tracked_labor.update!(
      en_name: "p_individual_trackedlaborratio",
      obj_name: "个人跟踪人力投入比例参考",
      import_guid: "p_individual_trackedlaborratio"
    )

    visit_mark_scores
    assert_manager_scores_follow(tracked_labor, scores)
  end

  test "supervisor groups keep dynamic columns and saved state independent" do
    high = evaluation_user_capabilities(:euc_supervisor_high)
    mid = evaluation_user_capabilities(:euc_supervisor_mid)
    mid.update!(coaching: 5)
    visit_mark_scores
    assert_selector "#supervisor-mark section", count: 2
    groups = JSON.parse(find("#supervisor-mark")["data-mark-score-groups"])
    groups.each_with_index do |group, index|
      within all("#supervisor-mark section")[index] do
        assert_selector "thead th", count: group.fetch("table_header").length + 5
        group.fetch("table_header").each do |header|
          assert_selector "th", text: header.fetch("Header")
        end
      end
    end
    high_section = find("#supervisor-mark section", text: high.user.chinese_name)
    mid_section = find("#supervisor-mark section", text: mid.user.chinese_name)
    within high_section do
      find("select[id$='-coaching']").select("符合标准")
      click_button "保存", exact: true
      assert_button "确定并提交", disabled: false
    end
    within mid_section do
      assert_button "确定并提交", disabled: true
      assert_equal "5", find("select[id$='-coaching']").value
    end
    assert_equal 3, high.reload.coaching
    assert_equal 5, mid.reload.coaching
  end

  test "supervisor performance references display ratios as percentages" do
    hours = job_role_evaluation_performances(:jrep_supervisor_high_individual_hours)
    hours.update!(obj_result_explain: "1.0392", obj_result_fixed: true)
    tracked_labor = hours.dup
    tracked_labor.update!(
      import_guid: "1002022116009",
      en_name: "p_individual_trackedlaborratio",
      obj_name: "个人跟踪人力投入比例参考",
      obj_result_explain: "0.001502217252589252"
    )
    job_role_evaluation_performances(:jrep_supervisor_high_managedproject_profit)
      .update!(obj_result_explain: "0.4564")
    job_role_evaluation_performances(:jrep_supervisor_high_individual_output)
      .update!(obj_result_explain: "21.49万")
    job_role_evaluation_performances(:jrep_supervisor_high_managedproject_output)
      .update!(obj_result_explain: "152.35")
    job_role_evaluation_performances(:jrep_supervisor_mid_individual_hours)
      .update!(obj_result_explain: "behind target")

    visit_mark_scores

    high = evaluation_user_capabilities(:euc_supervisor_high)
    within find("#supervisor-mark tbody tr", text: high.user.chinese_name) do
      %w[103.92% 0.15% 45.64% 21.49万 152.35].each do |result|
        assert_selector ".text-body-secondary", exact_text: result
      end
    end
    mid = evaluation_user_capabilities(:euc_supervisor_mid)
    within find("#supervisor-mark tbody tr", text: mid.user.chinese_name) do
      assert_selector ".text-body-secondary", exact_text: "behind target"
    end
  end

  private

  def assert_manager_scores_follow(reference, scores)
    within "#manager_a-mark" do
      headers = all("thead th", minimum: scores.size + 1).map(&:text)
      reference_index = headers.index(reference.obj_name)
      assert reference_index, "Expected the #{reference.obj_name} column"
      assert_equal scores.values, headers[reference_index + 1, scores.size]

      row = find("tbody tr", text: reference.user.chinese_name)
      cells = row.all("td")
      scores.keys.each_with_index do |accessor, index|
        within cells[reference_index + 1 + index] do
          assert_selector "select[id$='-#{accessor}']"
        end
      end
    end
  end

  def visit_mark_scores
    visit staff_mark_score_path(
      @manager,
      company_evaluation_ids: [company_evaluations(:ce_one).id],
      locale: "zh-CN"
    )
  end

  def employee_names
    all("tbody > tr").map { |row| row.all("td")[2].text }
  end
end
