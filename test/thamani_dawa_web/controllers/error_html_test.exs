defmodule ThamaniDawaWeb.ErrorHTMLTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.Template, only: [render_to_string: 4]

  test "renders 404.html" do
    html = render_to_string(ThamaniDawaWeb.ErrorHTML, "404", "html", [])
    assert html =~ "404"
    assert html =~ "This page is not here"
    assert html =~ "Back to home"
  end

  test "renders 403.html" do
    html = render_to_string(ThamaniDawaWeb.ErrorHTML, "403", "html", [])
    assert html =~ "You cannot open this page"
  end

  test "renders 500.html" do
    html = render_to_string(ThamaniDawaWeb.ErrorHTML, "500", "html", [])
    assert html =~ "Something went wrong"
    refute html =~ "Internal Server Error"
  end

  test "renders 400.html" do
    html = render_to_string(ThamaniDawaWeb.ErrorHTML, "400", "html", [])
    assert html =~ "400"
    assert html =~ "We could not process this request"
    assert html =~ "Back to home"
  end

  test "error pages never expose exception details" do
    for status <- 400..599 do
      code = Integer.to_string(status)

      html =
        render_to_string(ThamaniDawaWeb.ErrorHTML, code, "html",
          reason: RuntimeError.exception("private exception detail"),
          stack: [{SensitiveModule, :secret_function, 0, []}]
        )

      document = LazyHTML.from_fragment(html)
      assert LazyHTML.query(document, "#error-title") |> LazyHTML.text() != ""
      assert LazyHTML.query(document, "#error-home[href='/']") |> Enum.count() > 0
      refute LazyHTML.text(document) =~ "private exception detail"
      refute LazyHTML.text(document) =~ "SensitiveModule"
    end
  end

  test "production explicitly disables debugging and code reloading" do
    config = Config.Reader.read!(Path.expand("../../../config/prod.exs", __DIR__), env: :prod)
    endpoint = config[:thamani_dawa][ThamaniDawaWeb.Endpoint]

    assert endpoint[:debug_errors] == false
    assert endpoint[:code_reloader] == false
  end

  test "an unknown address renders the not found page", %{conn: conn} do
    conn = get(conn, "/this-page-does-not-exist")
    html = html_response(conn, 404)

    assert html =~ "This page is not here"
    assert html =~ "Back to home"
    assert html =~ ~s(href="/")
  end
end
