defmodule BezgelorWorld.Quest.DesignedAreas do
  @moduledoc """
  Designed places for EnterArea (22) objectives (and ActivateEntity ones that name nothing to use) the client
  data cannot place (#400): no map marker
  (`worldLocationsIdIndicator`) and no QuestDirection location. Retail completed them inside a
  TriggerVolume2, a server table the client does not have; `apps/bezgelor_data/priv/data/designed_quest_areas.json`
  stands in for it, one record per objective, with the evidence in `basis`:

    * `world_locations` - WorldLocation2 ids; `Quest.Info` gives them to the objective as its map markers,
      so being inside one completes it like any marker (`ObjectiveRules.at_location?/3`);
    * `zones` - WorldZone ids; entering one of them (or a sub-zone, `PlayerQuests.zone_entered/4`)
      completes the objective, for places the data names only as a zone;

  A record with `"also": true` adds its places to an objective that has markers of its own (the
  objective completes at either): for a marker the player cannot reach.

  A record with `"replace": true` takes the place of the markers the objective has: The Final Showdown's
  (3930) chamber and lair steps carry only the quest's marker in the mine, and completed there.
  So does Alpha Sanctum Expedition's "Make your way through" (19313, 19318), an ActivateEntity that names nothing
  to use: its one marker is the portal's, in the city, and the step was done there without going in.

  A record with `"stand_in": true` is for an ActivateEntity that has a TargetGroup (done by using or defeating
  one of its units) and is also done by being at the record's places, which take the place of its markers:
  "Find the Webwood Queen" (12591), whose retail way, a spiderbot disguise, the server does not have. Its
  `"travel_locations"` say where the player is sent when that is not where the step counts: Boon of Hydris' (11479)
  is done on arriving in the Water Temple, and the way in is the door on the bed of the lake.

  A record with `"place": true` is for an ActivateEntity whose `data` is not what the step is about (a placeholder
  creature, or one that stands elsewhere): the step is done at the record's places only, as one without `data` is.
  "Locate Stephanus the Traitor in the Exanite Resonance Tower" (17874, #2742) names "[PH] Warmaster Vek".

  A record with `"skipped": true` is for an optional step of the way to a place, of any type: being at the record's
  places completes it without it being done, as retail did as a player who had not taken it came in. The step keeps
  its own markers and is still done its own way too: "Take the Protostar Tram" to the Housing of the Future (17643,
  17644; `ObjectiveRules.skipped_at?/3`).

  A record with `"replace": true` may give a `"height"` (metres): how far above and below its places a player may be, in
  place of the markers' own height; and a `"radius"` (metres) in place of the markers' own and its floor of 15 m. "Get to
  the top of the Terraformer" (13414, 13421) is done on landing on the platform, not in flight over it or past it.

  A record may name a `"switch"` (one of `@switches`): `config :bezgelor_world, <switch>: false` leaves it
  out. Quest infos are built at boot (`Quest.Info.warm/0`), so a switch is read then.

  The set is a designed value (docs/design/designed-values.md, "Quests"). A missing file means no designed areas.
  """

  require Logger

  @file_name "designed_quest_areas.json"

  # Switches a record may name (`"switch"`), on by default. docs/design/designed-values.md.
  @switches %{"metal_maw_deepfreeze" => :metal_maw_deepfreeze}

  @doc """
  The designed area of an objective: `%{world_locations: [id], zones: [id], provenance: String.t()}`,
  or nil (none, or its switch is off).
  """
  @spec get(non_neg_integer()) :: map() | nil
  def get(objective_id) do
    case Map.get(all(), objective_id) do
      %{switch: switch} = area when is_atom(switch) and switch != nil ->
        if Application.get_env(:bezgelor_world, switch, true) != false, do: area

      area ->
        area
    end
  end

  @doc "Every designed area by objective id."
  @spec all() :: %{non_neg_integer() => map()}
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        loaded = load()
        :persistent_term.put({__MODULE__, :all}, loaded)
        loaded

      loaded ->
        loaded
    end
  end

  @doc false
  def parse(%{"areas" => areas}) do
    Map.new(areas, fn a ->
      {a["objective_id"],
       %{
         quest_id: a["quest_id"],
         world_locations: a["world_locations"] || [],
         travel_locations: a["travel_locations"] || [],
         zones: a["zones"] || [],
         also: a["also"] == true,
         replace: a["replace"] == true,
         stand_in: a["stand_in"] == true,
         place: a["place"] == true,
         skipped: a["skipped"] == true,
         height: a["height"],
         radius: a["radius"],
         switch: switch(a["switch"], a["objective_id"]),
         provenance: a["provenance"],
         basis: a["basis"]
       }}
    end)
  end

  def parse(_), do: %{}

  defp switch(nil, _objective_id), do: nil

  defp switch(name, objective_id) do
    case Map.fetch(@switches, name) do
      {:ok, switch} ->
        switch

      :error ->
        Logger.warning("[Quest] unknown switch #{inspect(name)} on designed area #{objective_id}")
        nil
    end
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      areas = parse(json)
      Logger.info("[Quest] #{map_size(areas)} designed area objectives")
      areas
    else
      error ->
        Logger.warning("[Quest] No designed quest areas (#{path}): #{inspect(error)}")
        %{}
    end
  end
end
