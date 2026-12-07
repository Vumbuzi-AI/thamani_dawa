defmodule ThamaniDawa.GS1.BatchNumber do
  @moduledoc """
  Batch (lot) numbers that GS1 Kenya's SSCC service accepts: 1 to 20
  letters and digits. GS1 AI (10) itself also allows punctuation such as
  `-` or `/`, but every SSCC this platform issues goes through that
  service, which rejects anything else, so batches are held to its rule.
  """

  import Ecto.Changeset, only: [validate_format: 4]

  @pattern ~r/^[A-Za-z0-9]{1,20}$/

  @message "can only use letters and digits, up to 20 characters. GS1 Kenya won't issue SSCC labels for other characters"

  def valid?(value) when is_binary(value), do: Regex.match?(@pattern, value)
  def valid?(_value), do: false

  def message, do: @message

  def validate(changeset, field),
    do: validate_format(changeset, field, @pattern, message: @message)

  @doc "The distinct batch numbers in `batches` that GS1 Kenya would reject."
  def rejected(batches), do: batches |> Enum.uniq() |> Enum.reject(&valid?/1)
end
