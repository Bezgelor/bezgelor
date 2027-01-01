defmodule BezgelorWorld.Scripts.Housing.GranokTrailer do
  @moduledoc """
  The Granok Trailer (HousingPlugItem 164, a 1x1 plot plug; GitHub #1020), a trailer with Granok squatters in it (text
  479002). A finished plug stands the Granok Door Knocker (Creature2 56188) at its door
  (`BezgelorWorld.Housing.Plugs.prop_units/2`). Research: `docs/research/2026-12-24-housing-scenery-plugs.md`.

  **From the client tables** (reference): the knocker is used with Spell4 62669 "Knocking on the Door" (5 m, a 5 s
  cooldown). The plug has no unit for the squatters.

  **Designed** (docs/design/designed-values.md, "Granok Trailer"): a knock is answered from inside a second later, with one
  of a few of the client's lines, never the same one twice in a row. No source says what a knock did.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context

  @knocker 56_188
  @answer_ms 1_200

  # LocalizedText ids: two ask who is there, one what the caller wants, four send them away.
  @lines [321_903, 244_493, 257_852, 457_806, 173_348, 208_146, 306_713]

  @doc "The Granok Door Knocker's Creature2 id."
  def knocker, do: @knocker

  @doc "The text ids of what is shouted from inside."
  def lines, do: @lines

  # Knocker => the last line from behind its door.
  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_activate(_player, %{creature_id: @knocker, guid: knocker}, kind, _ctx)
      when kind in [:activate, :plain],
      do: [{:timer, {:answer, knocker}, @answer_ms}]

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:answer, knocker}, _data, ctx) do
    said = Context.state(ctx) || %{}

    if Context.creature(ctx, knocker) do
      line = Enum.random(@lines -- [said[knocker]])
      {[{:say, knocker, {:text_id, line}}], Map.put(said, knocker, line)}
    else
      {[], Map.delete(said, knocker)}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
