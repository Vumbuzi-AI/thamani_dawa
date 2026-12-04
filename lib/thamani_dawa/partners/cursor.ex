defmodule ThamaniDawa.Partners.Cursor do
  @moduledoc """
  Opaque keyset cursors for Partner API pages.

  A cursor wraps the last integer id of the previous page. Clients must treat it
  as opaque and pass back `next_cursor` unchanged.
  """

  @max_id 9_223_372_036_854_775_807

  def encode(id) when is_integer(id), do: Base.url_encode64(Integer.to_string(id), padding: false)

  @doc "`nil` starts from the beginning (`{:ok, nil}`)."
  def decode(nil), do: {:ok, nil}

  def decode(value) when is_binary(value) and byte_size(value) <= 26 do
    with {:ok, integer} <- Base.url_decode64(value, padding: false),
         {id, ""} when id in 1..@max_id <- Integer.parse(integer) do
      {:ok, id}
    else
      _ -> invalid()
    end
  end

  def decode(_value), do: invalid()

  @doc """
  Splits a `limit + 1` fetch into a page and its `next_cursor`.
  """
  def page(rows, limit, id_fun \\ & &1.id) do
    page = Enum.take(rows, limit)
    next = if length(rows) > limit, do: encode(id_fun.(List.last(page)))
    {page, next}
  end

  defp invalid, do: {:error, {:validation, "cursor", "Use the cursor from the previous page."}}
end
