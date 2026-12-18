defmodule ThamaniDawa.GS1.SsccPracticeTest do
  # Toggles the :environment app env, so not async.
  use ExUnit.Case, async: false

  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.GoodsReceipts.SsccContents

  @practice "061600000000001230" |> binary_part(0, 17)
  @real "061612340000001230" |> binary_part(0, 17)

  defp sscc(body17), do: body17 <> Integer.to_string(Sscc.mod10_check_digit(body17))

  setup do
    previous = Application.get_env(:thamani_dawa, :environment)
    Application.put_env(:thamani_dawa, :reject_practice_ssccs, true)

    on_exit(fn ->
      Application.put_env(:thamani_dawa, :environment, previous)
      Application.put_env(:thamani_dawa, :reject_practice_ssccs, false)
    end)

    :ok
  end

  test "practice?/1 matches the 6160000 company prefix after the extension digit" do
    assert Sscc.practice?(sscc(@practice))
    assert Sscc.practice?(sscc("3" <> "6160000" <> "999999999"))
    refute Sscc.practice?(sscc(@real))
    refute Sscc.practice?("6160000")
    refute Sscc.practice?(nil)
  end

  test "production refuses practice SSCCs before any lookup" do
    Application.put_env(:thamani_dawa, :environment, :production)
    assert Sscc.reject_practice?(sscc(@practice))
    assert SsccContents.resolve(sscc(@practice)) == {:error, :practice_sscc}
    refute Sscc.reject_practice?(sscc(@real))
  end

  test "the check can be switched off for dev and test fixtures" do
    Application.put_env(:thamani_dawa, :environment, :production)
    Application.put_env(:thamani_dawa, :reject_practice_ssccs, false)
    refute Sscc.reject_practice?(sscc(@practice))
  end

  test "sandbox allows practice SSCCs" do
    Application.put_env(:thamani_dawa, :environment, :sandbox)
    refute Sscc.reject_practice?(sscc(@practice))
  end
end
