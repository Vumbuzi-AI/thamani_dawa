defmodule ThamaniDawa.Emails.TemplateTest do
  use ExUnit.Case, async: true

  alias ThamaniDawa.Emails.Template

  @values %{
    recipient_name: "Jane <Admin> & Co",
    organization_name: "Acme & Sons",
    inviter_name: "Alex",
    role_label: "Pharmacist",
    invite_validity_days: 7,
    confirm_validity_days: 3,
    reset_validity_days: 1,
    action_url: "https://thamanidawa.com/invites/token?x=1&y=2",
    username: "jane-scanner",
    pin: "SAMPLE-PIN",
    download_url: "https://thamanidawa.com/download-app",
    batch_number: "BATCH-1",
    gtin: "00123456789012",
    incident_reference: "INC-1"
  }

  test "every approved design renders with the canonical brand and a readable text version" do
    for type <- [
          :web_user_invite,
          :confirm_email,
          :reset_password,
          :mobile_pin,
          :mobile_pin_manufacturer,
          :mobile_pin_distributor,
          :recall_notice,
          :proposed_password_changed
        ] do
      html = Template.render(type, @values)
      text = Template.render_text(type, @values)

      assert html =~ ~s(src="https://thamanidawa.com/images/logo.png")
      assert html =~ "background-color:#EFEFF0"
      assert html =~ "Inter,Arial,Helvetica,sans-serif"
      assert html =~ "max-width:600px"
      assert html =~ "Jane &lt;Admin&gt; &amp; Co"
      assert text =~ "Jane <Admin> & Co"
      assert text =~ "The Thamani Dawa Team"
      refute html =~ "{{"
      refute html =~ "doop.design"
      refute html =~ "fonts.googleapis.com"
      refute html =~ "SAMPLE-PIN</span>"
    end
  end

  test "account action URLs are escaped in HTML and preserved in text and fallback links" do
    html = Template.render(:web_user_invite, @values)
    text = Template.render_text(:web_user_invite, @values)

    assert html =~ "https://thamanidawa.com/invites/token?x=1&amp;y=2"
    assert html =~ "Button not working?"
    assert text =~ @values.action_url
  end

  test "dynamic values cannot inject HTML or become template expressions" do
    values = %{@values | recipient_name: ~s|<img src=x onerror="alert(1)"> {{pin}}|}
    html = Template.render(:confirm_email, values)

    refute html =~ "<img src=x"
    assert html =~ "&lt;img"
    assert html =~ "{{pin}}"
    refute html =~ "SAMPLE-PIN"
  end

  test "mobile credentials are in the message but never the hidden preheader" do
    html = Template.render(:mobile_pin, @values)
    document = LazyHTML.from_document(html)
    preheader = document |> LazyHTML.filter("span") |> LazyHTML.text()

    refute preheader =~ @values.pin
    refute preheader =~ @values.username
    assert html =~ @values.pin
    assert html =~ "app-store.png"
    assert html =~ "google-play.png"
    assert html =~ "Download on the App Store"
    assert html =~ "Get it on Google Play"
    refute html =~ ".svg"
  end

  test "recall retains the GTIN, batch, incident and quarantine instruction" do
    text = Template.render_text(:recall_notice, @values)

    assert text =~ "00123456789012"
    assert text =~ "BATCH-1"
    assert text =~ "INC-1"
    assert text =~ "Quarantine any remaining stock"
  end

  test "incomplete messages fail before they can be sent" do
    assert_raise KeyError, fn ->
      Template.render(:web_user_invite, Map.delete(@values, :organization_name))
    end

    assert_raise ArgumentError, fn ->
      Template.render_text(:mobile_pin, %{@values | pin: nil})
    end
  end

  test "unsafe action URLs are rejected in both message formats" do
    for url <- [
          "javascript:alert(1)",
          "data:text/html,test",
          "//evil.com",
          "evil.com",
          "https://good.com\\@evil.com",
          "https://user@evil.com",
          "https://",
          " /invites/x"
        ] do
      values = %{@values | action_url: url}
      assert_raise ArgumentError, fn -> Template.render(:confirm_email, values) end
      assert_raise ArgumentError, fn -> Template.render_text(:confirm_email, values) end
    end
  end

  test "local and account-test token URLs remain supported" do
    for url <- ["http://localhost:5780/invites/x", "/invites/x", "[TOKEN]abc[TOKEN]"] do
      assert Template.render_text(:confirm_email, %{@values | action_url: url}) =~ url
    end
  end
end
