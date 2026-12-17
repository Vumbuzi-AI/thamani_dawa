defmodule ThamaniDawa.Environment do
  @moduledoc """
  Which kind of deployment this is: `:production` or `:sandbox`, from
  `TD_ENVIRONMENT` (see `config/runtime.exs`).

  A sandbox is a separate deployment with its own database and keys. It
  answers the same API, but GS1 member API calls go to
  `ThamaniDawa.GS1.MemberApiSimulator` instead of GS1 Kenya.
  """

  @environments [:production, :sandbox]

  @doc "The current environment. Defaults to `:production`."
  @spec current() :: :production | :sandbox
  def current do
    case Application.get_env(:thamani_dawa, :environment, :production) do
      env when env in @environments -> env
      other -> raise ArgumentError, "unknown TD_ENVIRONMENT #{inspect(other)}"
    end
  end

  def sandbox?, do: current() == :sandbox
  def production?, do: current() == :production

  @doc """
  Chooses the environment at boot from `TD_ENVIRONMENT` and the Mix env.

  An unset value is an error for a release (`:prod`), so a deployment can
  never fall back to production by mistake. Local development defaults to
  `:sandbox`, so it never reaches GS1 Kenya; tests default to `:production`.
  """
  @spec resolve(String.t() | nil, atom()) ::
          {:ok, :production | :sandbox} | {:error, :missing | :invalid}
  def resolve(value, mix_env) when value in [nil, ""] do
    case mix_env do
      :prod -> {:error, :missing}
      :dev -> {:ok, :sandbox}
      _ -> {:ok, :production}
    end
  end

  def resolve(value, _mix_env) do
    case parse(value) do
      {:ok, environment} -> {:ok, environment}
      :error -> {:error, :invalid}
    end
  end

  @doc "Parses a `TD_ENVIRONMENT` value. Empty means production."
  @spec parse(String.t() | nil) :: {:ok, :production | :sandbox} | :error
  def parse(value) when value in [nil, ""], do: {:ok, :production}

  def parse(value) when is_binary(value) do
    case value |> String.trim() |> String.downcase() do
      "production" -> {:ok, :production}
      "sandbox" -> {:ok, :sandbox}
      _ -> :error
    end
  end
end
