defmodule ThamaniDawaWeb.FaviconTest do
  use ThamaniDawaWeb.ConnCase, async: false

  test "release-versioned root icons remain publicly accessible", %{conn: conn} do
    for filename <- ~w(favicon.ico favicon.png favicon-32x32.png apple-touch-icon.png) do
      original = Application.app_dir(:thamani_dawa, "priv/static/#{filename}")
      contents = File.read!(original)
      digest = Base.encode16(:crypto.hash(:md5, contents), case: :lower)
      versioned = Path.rootname(original) <> "-#{digest}" <> Path.extname(original)
      created? = not File.exists?(versioned)
      if created?, do: File.write!(versioned, contents)

      try do
        response = get(recycle(conn), "/#{Path.basename(versioned)}?vsn=d")
        assert response(response, 200) == contents

        assert get_resp_header(response, "cache-control") == [
                 "public, max-age=31536000, immutable"
               ]
      after
        if created?, do: File.rm!(versioned)
      end
    end
  end

  test "landing page favicon resources are available without signing in", %{conn: conn} do
    for filename <-
          ~w(favicon.ico favicon-32x32.png favicon.svg apple-touch-icon.png site.webmanifest) do
      response = get(recycle(conn), "/landing/canonical/#{filename}")
      assert response(response, 200) != ""
    end
  end
end
