defmodule BezgelorWorld.Scripts.DetonatorDuplicates do
  @moduledoc """
  "Detonator Duplicates" (Quest2 6346, Auroria; GitHub #3209): the two spells of the probe's bar
  (`BezgelorWorld.Quest.RemoteProbes`), whose RavelSignal rows are retail's quest script.

    * **Clone Blackheart Detonator** (32888) does "Scan a Blackheart Detonator" (9723) when it is cast at a unit of its
      cast group (TargetGroup 3123: the running detonators 27456 and the ones that stand in the village, 28170). Its
      Disguise row turns the pilot into a hologram of one 4 s later.
    * **Detonate Detonator Projection** (32900) does "Use the Blackheart Detonator at the Skeech huts" (9724) when its
      blast reaches the hut's target unit (28280). Wherever it goes off the projection is spent and the connection ends
      (its row 65745 signals the caster itself): away from the huts the player has to fetch another bot.

  Times are a retail recording's (docs/design/designed-values.md, "Projectionbots (6346, 6440)").
  """
  use BezgelorWorld.Script, spell: [32_888, 32_900], objectives: [9723, 9724]

  alias BezgelorWorld.Quest.RemoteProbes
  alias BezgelorWorld.Script.Context

  @quest 6346
  @clone 32_888
  @detonate 32_900
  @scan_step 9723
  @blast_step 9724
  @detonators [27_456, 28_170]
  @hut 28_280
  # The pilot's own bar is back 1.1 s after the press.
  @blown_ms 1_100

  @impl true
  def on_cast(player, @clone, hit, ctx),
    do:
      if(hit?(ctx, hit, @detonators),
        do: [{:advance_objective, player, @scan_step, 1}],
        else: :ok
      )

  def on_cast(player, @detonate, hit, ctx) do
    done = if hit?(ctx, hit, [@hut]), do: [{:advance_objective, player, @blast_step, 1}], else: []
    ride = Context.mount_guid(ctx, player, RemoteProbes.for_quest(@quest))
    done ++ [{:timer, {:blown, player}, @blown_ms, ride}]
  end

  @impl true
  def on_timer({:blown, player}, ride, ctx) do
    if is_integer(ride) and
         Context.mount_guid(ctx, player, RemoteProbes.for_quest(@quest)) == ride,
       do: [{:dismount, player}],
       else: :ok
  end

  defp hit?(ctx, hit, creature_ids) do
    Enum.any?(hit, fn guid ->
      case Context.creature(ctx, guid) do
        %{creature_id: id} -> id in creature_ids
        _ -> false
      end
    end)
  end
end
