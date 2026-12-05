require "test_helper"
require_relative "../support/report_export_helpers"

class Edoc2UploadTest < ActiveSupport::TestCase
  include ReportExportHelpers

  setup do
    @euc = evaluation_user_capabilities(:euc_one)
    @euc.edoc_guid = "evaluation-guid"
    @euc.edoc_file_id = "123"
  end

  test "generating a PDF stores its GUID and closes the browser" do
    @euc.edoc_guid = nil
    visited_urls = []
    pdf_paths = []
    closed = false
    browser = Struct.new(:timeout).new(1)
    network = Ferrum::Network.new(browser)
    browser.define_singleton_method(:network) { network }
    browser.define_singleton_method(:go_to) { |url| visited_urls << url }
    browser.define_singleton_method(:pdf) { |path:| pdf_paths << path }
    browser.define_singleton_method(:quit) { closed = true }
    printing_url = ->(id:) { "http://example.com/staff/printing/#{id}" }

    with_replaced_method(Rails.application.routes.url_helpers, :staff_printing_url, printing_url) do
      with_replaced_method(Ferrum::Browser, :new, -> { browser }) do
        @euc.generate_pdf_file
      end
    end

    assert_equal [printing_url.call(id: @euc.id)], visited_urls
    assert_predicate @euc.reload.edoc_guid, :present?
    assert_equal [Rails.root.join("edoc_guid_pdf/#{@euc.edoc_guid}.pdf")], pdf_paths
    assert closed
  end

  test "failed rendering closes the browser without storing an archive GUID" do
    @euc.update!(edoc_guid: nil)
    closed = false
    browser = Struct.new(:timeout).new(1)
    network = Ferrum::Network.new(browser)
    browser.define_singleton_method(:network) { network }
    browser.define_singleton_method(:go_to) { |url| }
    browser.define_singleton_method(:pdf) { |path:| raise IOError, "rendering failed" }
    browser.define_singleton_method(:quit) { closed = true }
    printing_url = ->(id:) { "http://example.com/staff/printing/#{id}" }

    with_replaced_method(Rails.application.routes.url_helpers, :staff_printing_url, printing_url) do
      with_replaced_method(Ferrum::Browser, :new, -> { browser }) do
        assert_raises(IOError) { @euc.generate_pdf_file }
      end
    end

    assert closed
    assert_nil @euc.reload.edoc_guid
  end

  test "uploading a PDF stores its file ID and skips a repeat upload" do
    @euc.update!(edoc_guid: "evaluation-guid", edoc_file_id: nil)
    uploads = []
    upload = ->(path, name, guid) do
      uploads << [path, name, guid]
      [{"fileId" => "456"}]
    end

    with_replaced_method(Edoc2, :collect_archives_enclosure_file, upload) do
      @euc.upload_pdf_to_edoc
      assert_equal "456", @euc.reload.edoc_file_id
      @euc.upload_pdf_to_edoc
    end

    filename = "#{@euc.user.clerk_code}#{@euc.user.chinese_name}#{@euc.company_evaluation_template.title}_#{@euc.id}.pdf"
    assert_equal [[Rails.root.join("edoc_guid_pdf/evaluation-guid.pdf"), filename, "evaluation-guid"]], uploads
  end

  %w[0 1].each do |state|
    test "metadata follows dossier entry state #{state}" do
      dossier = {"dossierId" => "dossier-guid", "archTypeId" => "archive-type-guid", "entrystate" => state, "agencyFileNumber" => "archive-number"}
      metadata = with_edoc2_dossier(dossier) do
        @euc.upload_meta_arch("2026-07-01")
      end

      assert_equal state, metadata[:entrystate]
      assert_equal "dossier-guid", metadata[:dossierId]
      assert_equal "archive-type-guid", metadata[:archtypeid]
      assert_equal "evaluation-guid", metadata[:Id]
      assert_equal "2026-07-01", metadata[:writtendate]
      assert_equal [{fileId: 123, operateType: "upload"}], metadata[:fileList]
    end
  end

  test "metadata uses entry state zero for an archived dossier without an archive number" do
    dossier = {"dossierId" => "dossier-guid", "archTypeId" => "archive-type-guid", "entrystate" => "1", "agencyFileNumber" => ""}

    metadata = with_edoc2_dossier(dossier) do
      assert_equal({"result" => true, "code" => 0}, @euc.upload_meta_arch("2026-07-01"))
    end

    assert_equal "0", metadata[:entrystate]
    assert_equal "dossier-guid", metadata[:dossierId]
    assert_equal "archive-type-guid", metadata[:archtypeid]
    assert_equal [{fileId: 123, operateType: "upload"}], metadata[:fileList]
  end

  test "missing dossier state fails before submitting metadata" do
    with_edoc2_dossier({"dossierId" => "dossier-guid", "archTypeId" => "archive-type-guid"}) do
      assert_raises(KeyError) { @euc.upload_meta_arch("2026-07-01") }
    end
  end

  test "rejected metadata reports the missing archive number for an archived dossier" do
    dossier = {"dossierId" => "dossier-guid", "archTypeId" => "archive-type-guid", "entrystate" => "1", "agencyFileNumber" => ""}
    api_error = Edoc2::Edoc2API_Error.new("参数异常 (1992998)")

    metadata = with_edoc2_dossier(dossier, upload_error: api_error) do
      error = assert_raises(Edoc2::Edoc2API_Error) { @euc.upload_meta_arch("2026-07-01") }
      assert_includes error.message, "EUC #{@euc.id}: archived Edoc2 dossier dossier-guid has no archive number"
      assert_includes error.message, "1992998"
    end

    assert_equal "0", metadata[:entrystate]
  end

  private

  def with_edoc2_dossier(dossier, upload_error: nil)
    original_lookup = Edoc2.method(:get_dossier_and_arch_type_id_list)
    original_upload = Edoc2.method(:meta_arch)
    metadata = nil
    expected_clerk_code = @euc.user.clerk_code
    Edoc2.define_singleton_method(:get_dossier_and_arch_type_id_list) do |clerk_code|
      raise "Unexpected clerk code" unless clerk_code == expected_clerk_code

      [dossier]
    end
    Edoc2.define_singleton_method(:meta_arch) do |payload|
      metadata = payload
      raise upload_error if upload_error

      {"result" => true, "code" => 0}
    end
    yield
    metadata
  ensure
    Edoc2.define_singleton_method(:get_dossier_and_arch_type_id_list, original_lookup)
    Edoc2.define_singleton_method(:meta_arch, original_upload)
  end
end
