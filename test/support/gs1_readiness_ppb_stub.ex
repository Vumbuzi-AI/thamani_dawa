defmodule ThamaniDawa.Gs1ReadinessPpbStub do
  def submit_document(%{}, "manufacturer", "valid-manufacturer"), do: {:ok, 400, %{}}
  def submit_document(%{}, "distributor", "valid-distributor"), do: {:ok, 422, %{}}
  def submit_document(%{}, _role, "invalid"), do: {:ok, 401, %{}}
  def submit_document(%{}, _role, "forbidden"), do: {:ok, 403, %{}}
  def submit_document(%{}, _role, _key), do: {:error, :timeout}
end
