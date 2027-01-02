defmodule BezgelorWorld.Quest.FlankTanks do
  @moduledoc """
  The Flank Tanks of "Gates of Fire" (Quest2 7664, Dominion, and 8054, Exile; Southern Grimvault, GitHub #963): what the
  client's tables and three recordings of the quest say of them. `BezgelorWorld.Scripts.FlankTanks` plays the quest,
  `BezgelorWorld.Zone.Mounts` has the bars and the tanks' own health.

  The rows name each part by its quest tag ("Flank Tank - Activate - Q7664", "Flank Tank - Vehicle - Q7664", "Tank Root -
  Q7664", "Call in Flank Tank - Q7664/8054"). What a use of the tank does, and when the roots and the Leachers come, is
  read from the recordings. The arrival point is WorldLocation2 32352 for the Exiles (a recording shows the distances to
  the quest's three markers as the player arrives, 96, 185 and 276 m, which are this row's) and 30567 for the Dominion,
  the only row of its kind there.
  docs/design/designed-values.md, "Flank Tanks (7664, 8054)".
  """

  @tanks %{
    7664 => %{
      activator: 38_462,
      vehicle: 38_378,
      point: 38_456,
      arrival: {2949.823, -947.841, 193.757},
      yaw: 1.423,
      zone: 2119,
      commander: 37_864,
      background: 2,
      stuck: 359_551,
      incoming: 523_748,
      still_there: 523_747,
      not_here: 523_757,
      taken_out: 523_758,
      may_call: 551_527
    },
    8054 => %{
      activator: 40_234,
      vehicle: 40_233,
      point: 40_419,
      arrival: {569.976, -917.891, -108.805},
      yaw: -0.405,
      zone: 2687,
      commander: 40_148,
      background: 1,
      stuck: 448_247,
      incoming: 523_876,
      still_there: 523_875,
      not_here: 523_877,
      taken_out: 523_874,
      may_call: 552_934
    }
  }

  # (`background`: that of the commanders' own CommunicatorMessages rows in these quests.)

  # "Secure the Flank Points" and "Kill the Monolith Mauler": the steps a new tank can be called for.
  @call_steps [14_042, 14_043, 14_573, 14_574]
  @call_spell 61_038

  # What Tank Stomp crushes: the Deadly Desolate Peep and the Creeping Crawler of its TargetGroup 6861.
  @crushed [58_557, 46_330]

  @type tank :: %{
          activator: pos_integer(),
          vehicle: pos_integer(),
          point: pos_integer(),
          arrival: {float(), float(), float()},
          yaw: float(),
          zone: pos_integer(),
          commander: pos_integer(),
          background: pos_integer(),
          stuck: pos_integer(),
          incoming: pos_integer(),
          still_there: pos_integer(),
          not_here: pos_integer(),
          taken_out: pos_integer(),
          may_call: pos_integer()
        }

  @doc "The quests, 7664 and 8054."
  @spec quests() :: [pos_integer()]
  def quests, do: Map.keys(@tanks)

  @doc "The tank of `quest_id`, or nil."
  @spec tank(non_neg_integer()) :: tank() | nil
  def tank(quest_id), do: Map.get(@tanks, quest_id)

  @doc "The quest whose `key` (`:activator`, `:vehicle`, `:point`) is Creature2 `creature_id`, or nil."
  @spec quest_of(atom(), non_neg_integer() | nil) :: pos_integer() | nil
  def quest_of(key, creature_id),
    do: Enum.find_value(@tanks, fn {quest, tank} -> tank[key] == creature_id && quest end)

  @doc "Is Creature2 `creature_id` a tank that stands ready to be used?"
  @spec activator?(non_neg_integer()) :: boolean()
  def activator?(creature_id), do: quest_of(:activator, creature_id) != nil

  @doc "The spell the quest tracker offers for QuestObjective `objective_id`, Call in Flank Tank, or nil."
  @spec call_spell(non_neg_integer()) :: pos_integer() | nil
  def call_spell(objective_id), do: if(objective_id in @call_steps, do: @call_spell)

  @doc "Is `creature_id` one of the small foes Tank Stomp crushes (`Scripts.FlankTanks.Stomp`)?"
  @spec crushed?(non_neg_integer()) :: boolean()
  def crushed?(creature_id), do: creature_id in @crushed
end
