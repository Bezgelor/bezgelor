defmodule BezgelorWorld.Scripts.SunkenTempleHazards do
  @moduledoc """
  What destroys the Maintenance Probe in the circuit room of "The Sunken Temple" (6794, `Scripts.SunkenTemple`): the four
  Infesting Snoglugs (31682) by their aura (Spell4 46183, a pulse every 0.3 s within 4.5 m through 46184) and the leaking
  pipe (31629) by its Water Spray (35355: 2 s of telegraph, then the spray). Neither does damage: their one effect is a
  signal to retail's script, which `Scripts.SunkenTemple.destroyed/3` answers: for a player in the room, the probe or not.

  The beat of the spray (`spray_ms/0`) is measured on a recording of the live game (youtube.com/watch?v=jI__2rhHVUw at
  2:28:26 to 2:28:52): from the end of one spray to the end of the next, 11 s.

  The red circle round a snoglug is the aura's telegraph. Everybody is shown it with the unit (`BezgelorData.StandingAuras`), or
  who comes into view after the aura began would not see it; the aura cast here, which strikes, is not sent to the clients: they
  would draw a second circle.

  They run only with a player within `near_m/0`, which holds the whole room and the terminal from each of them. A snoglug
  looks every `look_ms/0`, less than the use of the terminal takes, so its aura is on before a probe arrives, and is on again
  after a fight or a death, which take it. Both are designed (docs/design/designed-values.md, "The Water Temple's circuits").
  """
  use BezgelorWorld.Script, creature: [31_682, 31_629]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.SunkenTemple

  @snoglug 31_682
  @aura 46_183
  @spray 35_355
  @spray_ms 11_000
  @look_ms 1_500
  @near_m 120.0

  @doc "From one spray of the pipe to the next (ms)."
  def spray_ms, do: @spray_ms

  @doc "How often a snoglug looks for a player near and for its aura (ms)."
  def look_ms, do: @look_ms

  @doc "How near a player has to be for the hazards to run (m)."
  def near_m, do: @near_m

  @impl true
  def on_load(ctx) do
    case Context.owner(ctx) do
      %{creature_id: @snoglug} -> [{:timer, :look, @look_ms}]
      _ -> [{:timer, :spray, @spray_ms}]
    end
  end

  @impl true
  def on_timer(:look, _data, ctx) do
    home? = not match?(%{ai_state: :evade}, Context.owner(ctx))

    aura =
      case {anyone_near?(ctx), aura?(ctx)} do
        # (A cast of a snoglug on its way home would start on the clients and never end.)
        {true, false} when not home? -> []
        {true, false} -> [{:cast, :self, @aura, :self, unsent: true}]
        {false, true} -> [{:remove_aura, :self, @aura}]
        _ -> []
      end

    aura ++ [{:timer, :look, @look_ms}]
  end

  def on_timer(:spray, _data, ctx) do
    spray = if anyone_near?(ctx), do: [{:cast, :self, @spray, :self}], else: []
    spray ++ [{:timer, :spray, @spray_ms}]
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_ravel_signal(_spell4_id, signals, ctx) do
    signals
    |> Enum.map(&elem(&1, 0))
    |> Enum.uniq()
    |> Enum.flat_map(&SunkenTemple.destroyed(ctx, &1, :hazard))
  end

  defp anyone_near?(ctx) do
    case Context.owner(ctx) do
      %{position: position} -> Context.players_in_range(ctx, position, @near_m) != []
      _ -> false
    end
  end

  defp aura?(ctx) do
    case Context.owner(ctx) do
      %{guid: guid} -> Context.stacks(ctx, guid, @aura) > 0
      _ -> false
    end
  end
end
