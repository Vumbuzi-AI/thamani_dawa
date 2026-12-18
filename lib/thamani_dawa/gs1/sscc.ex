defmodule ThamaniDawa.GS1.Sscc do
  @moduledoc """
  SSCC-18 check digits.

  Case SSCCs are minted by `ThamaniDawa.GS1.MemberApi` (`create_sscc`). This
  module only checks digits on identifiers the platform stores or scans.
  """

  @doc "Whether `code` is 18 digits ending in the correct check digit."
  @spec valid?(term()) :: boolean()
  def valid?(code) when is_binary(code) do
    Regex.match?(~r/\A[0-9]{18}\z/, code) and
      mod10_check_digit(binary_part(code, 0, 17)) == String.to_integer(String.last(code))
  end

  def valid?(_code), do: false

  @practice_prefix "6160000"

  @doc """
  Whether `code` is a practice SSCC: 18 digits whose company prefix (the
  seven digits after the extension digit) is `#{@practice_prefix}`.

  The Simulator page and `ThamaniDawa.GS1.MemberApiSimulator` mint SSCCs under
  this prefix. It is not assigned to any real company.
  """
  @spec practice?(term()) :: boolean()
  def practice?(code) when is_binary(code) do
    Regex.match?(~r/\A[0-9]{18}\z/, code) and binary_part(code, 1, 7) == @practice_prefix
  end

  def practice?(_code), do: false

  @doc """
  Whether a practice SSCC must be refused here. Only production refuses them:
  the sandbox deployment mints real-looking SSCCs under the same prefix. Dev
  and test turn the check off (`:reject_practice_ssccs`), since their
  fixtures use the simulator prefix.
  """
  @spec reject_practice?(term()) :: boolean()
  def reject_practice?(code) do
    Application.get_env(:thamani_dawa, :reject_practice_ssccs, true) and
      ThamaniDawa.Environment.production?() and practice?(code)
  end

  @doc """
  Computes the GS1 Mod-10 check digit for a numeric string.

  Weights alternate 3, 1, 3, 1, … from the rightmost digit of `digits`.
  """
  @spec mod10_check_digit(String.t()) :: non_neg_integer()
  def mod10_check_digit(digits) when is_binary(digits) do
    sum =
      digits
      |> String.reverse()
      |> String.graphemes()
      |> Enum.with_index()
      |> Enum.reduce(0, fn {digit, index}, acc ->
        weight = if rem(index, 2) == 0, do: 3, else: 1
        acc + String.to_integer(digit) * weight
      end)

    rem(10 - rem(sum, 10), 10)
  end
end
