defmodule ThamaniDawa.Uploads do
  @moduledoc """
  Where uploaded documents are written.

  Files are served from `/uploads/...` by `Plug.Static` out of the app's
  `priv/static/uploads`. In dev and test that is also where they are written
  (relative to the project root). A release sets `TD_UPLOADS_DIR` to a
  persistent volume and links `priv/static/uploads` to it (see
  `Dockerfile.coolify`), so uploads survive container updates.
  """

  @default_root "priv/static/uploads"

  @doc "The uploads root directory."
  def root, do: Application.get_env(:thamani_dawa, :uploads_dir, @default_root)

  @doc "A directory under the uploads root, such as `goods_receipts`."
  def dir(subdir) when is_binary(subdir), do: Path.join(root(), subdir)
end
