defmodule BezgelorPortalWeb.InstanceCatalog do
  @moduledoc """
  The instances and world bosses the `/features/dungeons` page lists: only the
  ones that are built, each with the fidelity level the Workshop's
  [instance page](/community/docs/instance-testing) gives it.

  Group sizes, levels and encounter counts come from the instance data files
  (`BezgelorData.Instances`, `priv/data/instances/*.json`). The level labels are
  kept here by hand, because they are findings (they follow the generated
  results in `docs/community/instance-testing.md`; a test checks that every
  entry's level still appears there), and so is the short list of what is not
  built.
  """

  alias BezgelorData.Instances

  # slug, level label (the fidelity scale of the instance page), notes
  @dungeons [
    {"stormtalons-lair", "3", "Blade-Wind the Invoker, Aethros and Stormtalon, with minibosses."},
    {"ruins-of-kel-voreth", "2", "Grond, Gurka, Drokk and Trogun."},
    {"skullcano", "2", "Tugga, Thunderfoot, Bosun Octog, Gruh'ar and Mordechai, with two gauntlets."},
    {"sanctuary-of-the-swordmaiden", "2", "Shallaos, Ondu, Skash, Rayna and Selene, with minibosses and relics."},
    {"protogames-academy", "2", "A gauntlet, medals and challenges."},
    {"ultimate-protogames", "2", "A six-room run, with medals and challenge rules."}
  ]

  @adventures [
    {"hycrest-insurrection", "2", "An Exile adventure with an intro vote, branch votes and a stage restart."},
    {"siege-of-tempest-refuge", "2", "Troop placement, divisions, turrets and bombs, with a version for each faction."},
    {"crimelords-of-whitevale", "2", "Six rounds against the gangs of Whitevale, with votes and a finale. It is not in the group finder for now."},
    {"malgrave-trail", "2", "A caravan with water, feed and crew, and route votes."},
    {"war-of-the-wilds", "2", "Capture control points, level up your army and break the enemy's shrines."},
    {"bay-of-betrayal", "2", "A race through Levian Bay against rival acolytes, using Eldan technology, to face Calidor Antevian."}
  ]

  @expeditions [
    {"fragment-zero", "2", "Follow the friendly Skeech into an ambush, search three wings of an infested asteroid for a missing crew, and run back to the ship with Captain Hugo."},
    {"outpost-m-13", "1 to 2", "Two bosses."},
    {"infestation", "2", "Close the vents, seal the hull breaches of a cargo ship, defend its medical bay and kill the Cyclopean Parasite."},
    {"evil-from-the-ether", "1 to 2", "Phases and medals."},
    {"rage-logic", "1", "Choose a speeder, land on an asteroid of Ragebots, disable their factory and destroy Axiom."},
    {"space-madness", "1+", "A research station goes mad: fight down through stages of hallucinations, each with its boss, and report the lab safe."},
    {"deep-space-exploration", "1", "Your ship is abducted: free the crew from the Steelfin's Steel Serpent, kill Riptide and set the ship upright."},
    {"the-gauntlet", "1", "A game show with you as the contestants: arenas, rivals and a Main Event of three rounds."}
  ]

  # Raids carry a longer note: the level is not one number.
  @raids [
    {"genetic-archives", "1 throughout; its six bosses are 2, and four of them 3",
     "Six bosses, among them X-89, Kuralak, the Prototypes, Phage Maw, the Phageborn Convergence and Dreadphage Ohmna."},
    {"datascape", "2; the three elemental pair rooms 1+",
     "Six main bosses (System Daemons, Maelstrom Authority, Gloomclaw, Volatility Lattice, Limbo Infomatrix and Avatus) and three elemental pair rooms."},
    {"redmoon-terror", "2; Mordechai 3; the Engineers, the Starmap and Laveka 1+",
     "Seven bosses aboard the Marauders' ship (Swabbie Ski'Li, the Robomination, the Redmoon Engineers, Mordechai Redmoon, Star-Eater the Voracious, the Starmap and Laveka the Dark-Hearted) and fifteen minibosses."},
    {"initialization-core-y83", "3; the way in and the trash 1",
     "One fight against three Prime Evolutionary Operants at once, reached through a corridor of rogue robots and a door that six control panels unlock."}
  ]

  @world_bosses [
    {"kraggar", "3"},
    {"metal-maw", "2"},
    {"metal-maw-prime", "2"},
    {"scorchwing", "2"},
    {"dreamspore", "2"},
    {"gargantua", "2"},
    {"grendelus", "2"},
    {"king-honeygrave", "2"},
    {"mechathorn", "2"},
    {"king-plush", "2"},
    {"zoetic", "2"},
    {"tower-engineer-renhakul", "2"},
    {"sulak", "2"}
  ]

  @not_built [
    "Riot in the Void",
    "Coldblood Citadel"
  ]

  def dungeons, do: build(@dungeons)
  def adventures, do: build(@adventures)
  def expeditions, do: build(@expeditions)
  def raids, do: build(@raids)

  @doc "The built world bosses (name, level)."
  def world_bosses do
    for {slug, level} <- @world_bosses do
      %{slug: slug, name: instance(slug)["name"], level: level}
    end
  end

  @doc "Instances in the data that are not built yet, by name."
  def not_built, do: @not_built

  @doc "Every `{slug, level}` listed, for the test that checks them against the instance page."
  def all_levels do
    for {slug, level, _} <- @dungeons ++ @adventures ++ @expeditions ++ @raids, do: {slug, level}
  end

  defp build(entries) do
    for {slug, level, notes} <- entries do
      inst = instance(slug)

      %{
        slug: slug,
        name: inst["name"],
        level: level,
        notes: notes,
        players: Instances.max_players(inst),
        entry_level: entry_level(inst),
        encounters: encounter_count(inst)
      }
    end
  end

  defp instance(slug) do
    Instances.get(slug) || raise ArgumentError, "no instance #{slug} in the data"
  end

  # The level a player gets in at: the group finder's, or the lowest the instance's portal takes. The creatures of most
  # expeditions are a level or more above it.
  defp entry_level(%{"level" => level}) when is_map(level) do
    level["queue_min"] || List.first(level["portal_level_range"] || []) || level["normal_creature_level"] ||
      level["creature_level"]
  end

  defp entry_level(_), do: nil

  # Boss and miniboss encounters in the data file.
  defp encounter_count(%{"encounters" => encounters}) when is_list(encounters), do: length(encounters)
  defp encounter_count(_), do: nil
end
