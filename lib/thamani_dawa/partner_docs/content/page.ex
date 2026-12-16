defmodule ThamaniDawa.PartnerDocs.Content.Page do
  @moduledoc "One documentation page."
  @enforce_keys [:slug, :title, :kind, :summary, :body]
  defstruct [:slug, :title, :kind, :summary, :body, :operation_id]

  @type t :: %__MODULE__{
          slug: String.t(),
          title: String.t(),
          kind: :guide | :reference,
          summary: String.t(),
          body: String.t(),
          operation_id: String.t() | nil
        }
end
