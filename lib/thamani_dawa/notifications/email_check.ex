defmodule ThamaniDawa.Notifications.EmailCheck do
  @moduledoc "Spots likely typos in email domains so people can fix them before saving."

  @format ~r/^[^\s]+@[^\s]+\.[a-zA-Z]{2,}$/
  @common ~w(gmail.com yahoo.com outlook.com hotmail.com icloud.com live.com)
  @typos %{
    "gmial.com" => "gmail.com",
    "gmal.com" => "gmail.com",
    "gmail.co" => "gmail.com",
    "gmail.con" => "gmail.com",
    "gamil.com" => "gmail.com",
    "yaho.com" => "yahoo.com",
    "yahoo.co" => "yahoo.com",
    "outlok.com" => "outlook.com",
    "hotmal.com" => "hotmail.com",
    "hotmail.co" => "hotmail.com"
  }

  def valid?(email), do: Regex.match?(@format, email)

  @doc "A corrected address when the domain looks like a typo of a common one, else nil."
  def suggestion(email) do
    with [local, domain] <- String.split(String.downcase(email), "@", parts: 2),
         fixed when not is_nil(fixed) <- fix(domain),
         true <- fixed != domain do
      "#{local}@#{fixed}"
    else
      _ -> nil
    end
  end

  defp fix(domain) do
    Map.get(@typos, domain) ||
      Enum.find(@common, fn known ->
        domain != known and String.jaro_distance(domain, known) > 0.92
      end)
  end
end
