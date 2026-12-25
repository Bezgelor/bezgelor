defmodule BezgelorWorld.Scripts.GoopCannon do
  @moduledoc """
  What the GOOP Cannon of "GOOPed!" (6975) tells its user: a story panel about the nanites when a shot hits.

  The cannon (Spell4 36528) casts 69964 at the point it was aimed at. That spell's third row is a RavelSignal (18189) to
  retail's server script, which we do not have. A recording of the live game shows what it did
  (https://www.youtube.com/watch?v=RmmguYW-61w&t=286 and https://www.youtube.com/watch?v=32X1tSERU98, 2014-01-17, beta):

    * a clone hit: "The high concentration of nanites interferes with the clone's augmentation." (483200);
    * a construct hit: "The high concentration of nanites overwhelms the construct's sensors." (483186);
    * the panel comes with the hit and stays 5 s;
    * nine of the thirteen shots that hit a unit showed one. The other four hit 24, 26, 38 and 44 s after the last shot
      that showed one, whatever either had hit. Seven of the nine hit 45 s or more after it; the first one of each
      recording has no known gap. So a player gets no new panel for 45 s (derived).

  The recording shows no shot at a Glitchbyte or an Augmented Celestial Razortusk, and the client has no third text:
  they show nothing (docs/design/designed-values.md, Quests).
  """
  use BezgelorWorld.Script, spell: 69_964

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Quest.Relations
  alias BezgelorWorld.Script.Context

  # The TargetGroups of the step's clones (the four of the site, the two of quest 6972) and of its constructs.
  @clones [3898, 4152]
  @constructs [3927]
  @clone_text 483_200
  @construct_text 483_186
  @panel_ms 5_000
  @pause_ms 45_000

  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_cast(player, _spell4_id, hit, ctx) do
    now = Context.now(ctx)
    # (Only the pauses still running are kept: %{player guid => when the last panel came}.)
    shown = Map.filter(Context.state(ctx) || %{}, fn {_player, at} -> now - at < @pause_ms end)
    hit_ids = for guid <- hit, %{creature_id: id} <- [Context.creature(ctx, guid)], do: id

    case text(hit_ids) do
      text when is_integer(text) and not is_map_key(shown, player) ->
        panel = ServerStoryPanelCustomShow.new(:default, text, duration_ms: @panel_ms)
        {[{:packet, player, panel}], Map.put(shown, player, now)}

      _ ->
        {[], shown}
    end
  end

  @doc "The panel's LocalizedText for the Creature2 ids a shot hit: the first clone's or construct's, nil for none."
  @spec text([non_neg_integer()]) :: pos_integer() | nil
  def text(creature_ids) do
    Enum.find_value(creature_ids, fn id ->
      groups = Relations.target_groups(id)

      cond do
        Enum.any?(@clones, &(&1 in groups)) -> @clone_text
        Enum.any?(@constructs, &(&1 in groups)) -> @construct_text
        true -> nil
      end
    end)
  end
end
