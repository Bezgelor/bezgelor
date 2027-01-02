defmodule BezgelorPortalWeb.Language do
  @moduledoc """
  Which language a page is shown in: the one the reader chose (`?lang=`), or else the first of the browser's
  (`Accept-Language`) that the page offers, or else English.
  """

  @default "en"
  @names %{"en" => "English", "fr" => "Français", "de" => "Deutsch"}

  @doc "The language of a page that has no translation."
  def default, do: @default

  @doc "A language's own name, as its readers look for it."
  def name(code), do: Map.fetch!(@names, code)

  @doc """
  The language to show out of `offered` (codes such as `"fr"`). `asked` is the value of `?lang=`, which may be
  anything a reader can type; `header` is the browser's `Accept-Language`, `""` when it sent none.
  """
  @spec choose(term(), String.t(), [String.t()]) :: String.t()
  def choose(asked, header, offered) do
    if asked in offered, do: asked, else: preferred(header, offered)
  end

  # "fr-CA,fr;q=0.9,en;q=0.5": the highest weight wins, the first of equals, and a weight of 0 means never.
  defp preferred(header, offered) do
    header
    |> String.split(",")
    |> Enum.map(&weighed/1)
    |> Enum.filter(fn {code, weight} -> weight > 0 and code in offered end)
    |> Enum.max_by(fn {_code, weight} -> weight end, fn -> {@default, 0.0} end)
    |> elem(0)
  end

  # A region reads its language's translation: "fr-CA" is "fr".
  defp weighed(part) do
    [range | params] = String.split(part, ";")
    [code | _region] = range |> String.trim() |> String.downcase() |> String.split("-")
    {code, Enum.find_value(params, 1.0, &weight(String.trim(&1)))}
  end

  defp weight("q=" <> number) do
    case Float.parse(number) do
      {weight, _rest} -> weight
      :error -> 0.0
    end
  end

  defp weight(_other), do: nil
end
