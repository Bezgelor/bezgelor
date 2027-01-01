defmodule BezgelorMod.Rulesets.Texts do
  @moduledoc "The lines the module says to players, and the names in them."

  alias Bezgelor.Hooks.PlayerDeath
  alias BezgelorMod.Rulesets.{Run, Ruleset}

  @doc "What is kept of a fall: the cause, and the names of the place and of the killer where they are known."
  @spec fall_data(PlayerDeath.t()) :: map()
  def fall_data(%PlayerDeath{} = death) do
    %{
      "cause" => to_string(death.cause),
      "world_id" => death.world_id,
      "zone_id" => death.zone_id,
      "place" => zone_name(death.zone_id),
      "killer" => death.killer && death.killer[:name]
    }
    |> Map.reject(fn {_key, value} -> value in [nil, ""] end)
  end

  @doc "How a run ended, after \"fell\": `at level 12 in Galeras to Skeech Raider`."
  @spec fall(Run.t()) :: String.t()
  def fall(%Run{} = run) do
    [
      run.ended_level && "at level #{run.ended_level}",
      run.data["place"] && "in #{run.data["place"]}",
      cause(run.data)
    ]
    |> Enum.filter(& &1)
    |> Enum.join(" ")
  end

  defp cause(%{"killer" => killer}), do: "to #{killer}"
  defp cause(%{"cause" => "fall"}), do: "from a great height"
  defp cause(_data), do: nil

  @spec fell(String.t() | nil, Run.t()) :: String.t()
  def fell(name, run),
    do: String.trim("Hardcore: #{name || "A character"} fell #{fall(run)}") <> "."

  @spec you_fell(Run.t()) :: String.t()
  def you_fell(run) do
    String.trim("Your Hardcore run is over: you fell #{fall(run)}") <>
      ". You keep your character and all it has, and play on without the rules."
  end

  @spec left(Ruleset.t()) :: String.t()
  def left(ruleset), do: "You have left #{ruleset.name}. Its rules no longer apply."

  @spec finished(Ruleset.t()) :: String.t()
  def finished(ruleset),
    do:
      "#{ruleset.name} is complete: you reached level #{ruleset.finish_level}. Its rules are lifted."

  @doc "The name of an item in English, or its number."
  @spec item(pos_integer()) :: String.t()
  def item(id) do
    with {:ok, item} <- BezgelorData.get_item(id),
         name when is_binary(name) and name != "" <- BezgelorData.text_or_nil(item.name_text_id) do
      plain(name)
    else
      _ -> "item #{id}"
    end
  end

  # A title has two texts: as it stands beside a name, with a place for it, and alone ("The Dauntless").
  @doc "The name of a title, or its number."
  @spec title(pos_integer()) :: String.t()
  def title(id) do
    with {:ok, title} <- BezgelorData.Store.get_character_title(id),
         name when is_binary(name) and name != "" <-
           BezgelorData.text_or_nil(title.localizedTextIdTitle) do
      plain(name)
    else
      _ -> "#{id}"
    end
  end

  defp zone_name(id) when is_integer(id) do
    with {:ok, zone} <- BezgelorData.get_zone(id),
         name when is_binary(name) <- BezgelorData.text_or_nil(zone.name_text_id) do
      plain(name)
    else
      _ -> nil
    end
  end

  defp zone_name(_id), do: nil

  # The client's names carry their plural in braces: "Plushie (Snoglug){p:Plushies (Snoglug)}".
  defp plain(name), do: String.replace(name, ~r/\{[^}]*\}/, "")
end
