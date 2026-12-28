defmodule BezgelorWorld.Quest.PsiDrones do
  @moduledoc """
  The two drones of "Rocket Surgery" (Quest2 9062, Dominion, and 9121, Exile; Cankertube Swamp, GitHub #1256): what the
  client's tables and a recording of the Exiles' quest say of them. `BezgelorWorld.Scripts.PsiDrones` plays the quest,
  `BezgelorWorld.Zone.Mounts` has the bar and the flight.

  The rows name each part by its quest tag ("Q9121 - Drone Remote Controller", "Q9121 - Overdrone - EX - Vehicle", "Q9062 Q9121 -
  Psi-Pository Deployment Target"). The calls are CommunicatorMessages rows of the Freebot the drone is made of (Override
  54241, Dipswitch 53318). What it says after each drop has no row; the recording has the Exiles' lines, and no line of the
  Dominion's is known.
  docs/design/designed-values.md, "Psi-pository drones (9062, 9121)".
  """

  @target 52_686

  @drones %{
    9062 => %{
      controller: 52_711,
      vehicle: 52_717,
      hover: {2216.793, -1088.589, -5140.169},
      freebot: 53_318,
      briefing: 5257,
      too_low: 571_699,
      burning: [5260, 5261, 5262],
      drops: %{},
      waiting: nil
    },
    9121 => %{
      controller: 54_451,
      vehicle: 54_444,
      hover: {2184.372, -1069.304, -5403.359},
      freebot: 54_241,
      briefing: 5371,
      too_low: 571_700,
      burning: [5375, 5376, 5377, {:text, 519_250, 54_241, %{background: 1}}],
      drops: %{
        1 => 519_230,
        2 => 519_229,
        3 => 519_228,
        4 => 519_227,
        5 => 571_591,
        6 => 571_593,
        7 => 571_594,
        8 => 571_595
      },
      # After the fourth drop, when the next one is not made at once.
      waiting: {4, 571_590}
    }
  }

  @type drone :: map()

  @doc "The quests, 9062 and 9121."
  @spec quests() :: [pos_integer()]
  def quests, do: Map.keys(@drones)

  @doc "The drone of `quest_id`, or nil."
  @spec drone(non_neg_integer()) :: drone() | nil
  def drone(quest_id), do: Map.get(@drones, quest_id)

  @doc "The quest whose `key` (`:controller`, `:vehicle`) is Creature2 `creature_id`, or nil."
  @spec quest_of(atom(), non_neg_integer() | nil) :: pos_integer() | nil
  def quest_of(key, creature_id),
    do: Enum.find_value(@drones, fn {quest, drone} -> drone[key] == creature_id && quest end)

  @doc "The unit on a Globellum Spawn that a psi-pository is dropped at."
  @spec target() :: pos_integer()
  def target, do: @target
end
