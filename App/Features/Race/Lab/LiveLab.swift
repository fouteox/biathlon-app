#if DEBUG
    import BiathlonKit
    import SwiftUI

    /// The live screen's design lab, `--live-lab [variant]` in a Debug build: each mockup of the race
    /// screen runs on the sample's race, live at `--sample-speed` or replayed, without a server.
    enum LabVariant: String, CaseIterable, Identifiable {
        // The standings, the targets on the athlete's own row.
        case listeUnique = "liste-unique"
        case ordreDeCourse = "ordre-de-course"
        case pasDeTirFixe = "pas-de-tir-fixe"
        // The course, a dot per athlete.
        case pisteLineaire = "piste-lineaire"
        case boucle
        case tours
        // The laps' lines again, each placing a dot between two timing points another way.
        case fluideAllure = "fluide-allure"
        case fluidePeloton = "fluide-peloton"
        case fluideApproche = "fluide-approche"
        case fluideReplay = "fluide-replay"
        // The same lines again, each dot nearer the athlete: the range's arrival timed, the course's
        // heights read, the uncertainty drawn.
        case justeArrivee = "juste-arrivee"
        case justeProfil = "juste-profil"
        case justeBande = "juste-bande"
        case justeReplay = "juste-replay"
        // The same lines on loops that climb as a World Cup's, their heights as a survey gives
        // them: the heights read as a skier skis them, then the rule the race's splits tell, each
        // athlete's pace on the same terrain, and the dot gliding onto the range; the replay under
        // the rule the whole race tells.
        case realisteLisse = "realiste-lisse"
        case realisteAppris = "realiste-appris"
        case realisteAthlete = "realiste-athlete"
        case realisteTir = "realiste-tir"
        case realisteReplay = "realiste-replay"
        // The heights read by a power balance too, the pace from the whole field, and the band where
        // the athlete is eight times out of ten, drawn for the favourite and the athlete tapped once it
        // outgrows the dot: a fading trail, a capsule, the capsule on the folded lines, a replay.
        case precisTrainee = "precis-trainee"
        case precisCapsule = "precis-capsule"
        case precisRepliee = "precis-repliee"
        case precisReplay = "precis-replay"
        // The replay's controls.
        case lecteurBarre = "lecteur-barre"
        case lecteurCompact = "lecteur-compact"
        case lecteurChapitres = "lecteur-chapitres"
        // The mockups put together.
        case combinaisonA = "combinaison-a"
        case combinaisonB = "combinaison-b"
        case combinaisonC = "combinaison-c"
        case combinaisonD = "combinaison-d"
        // The screen put together from the families below: the « repli »'s layout, the crossings' marks,
        // those out of the race folded in place, the dots of « Piste juste ».
        case combinaisonE = "combinaison-e"
        case combinaisonF = "combinaison-f"
        // Spare rounds, relay teams, a crowded range, the individual's minutes.
        case piocheEmplacements = "pioche-emplacements"
        case piocheMarquees = "pioche-marquees"
        case piocheSequence = "pioche-sequence"
        case relaisEquipes = "relais-equipes"
        case relaisRelayeurs = "relais-relayeurs"
        case relaisBande = "relais-bande"
        case pasDeTirDense = "pas-de-tir-dense"
        case individuelMinute = "individuel-minute"
        // The standings in an order that stays put, those out of the race below.
        case classementVirtuel = "classement-virtuel"
        case pointTenu = "point-tenu"
        case basculeDouce = "bascule-douce"
        // Several rows changing place in the same update, head to head.
        case croisementsEnsemble = "croisements-ensemble"
        case croisementsCascade = "croisements-cascade"
        case croisementsMarques = "croisements-marques"
        case croisementsFenetre = "croisements-fenetre"
        // Head to head, those who leave the race; then what each rule does on whole races.
        case horsCourseGlisse = "hors-course-glisse"
        case horsCourseRepli = "hors-course-repli"
        case horsCourseDistance = "hors-course-distance"
        case horsCourseBandeau = "hors-course-bandeau"
        case horsCourseMesures = "hors-course-mesures"
        // The combination C put right: nothing the race does pushes the standings.
        case finitionTemoin = "finition-temoin"
        case finitionReserve = "finition-reserve"
        case finitionScene = "finition-scene"
        case finitionBandeau = "finition-bandeau"
        case finitionRepli = "finition-repli"
        case finitionReserveReplay = "finition-reserve-replay"
        case finitionSceneReplay = "finition-scene-replay"
        case finitionBandeauReplay = "finition-bandeau-replay"
        case finitionRepliReplay = "finition-repli-replay"
        // The « repli »'s board under realistic packs: what an update that moves many rows does.
        case pelotonsTemoin = "pelotons-temoin"
        case pelotonsPlafond = "pelotons-plafond"
        case pelotonsEcran = "pelotons-ecran"
        case pelotonsGroupes = "pelotons-groupes"
        case pelotonsResume = "pelotons-resume"
        // `combinaison-e` and `-f` with a rule that keeps the favourite in view and one that tells in
        // words what moves too much: pinned, in the track's line, in a bar, or the range in one row.
        case favoriEpingle = "favori-epingle"
        case favoriEpingleReplay = "favori-epingle-replay"
        case favoriPiste = "favori-piste"
        case favoriPisteReplay = "favori-piste-replay"
        case favoriCapsule = "favori-capsule"
        case favoriCapsuleReplay = "favori-capsule-replay"
        case favoriBloc = "favori-bloc"
        case favoriBlocReplay = "favori-bloc-replay"
        // `combinaison-e` and `-f` with the pin, the résumé where it takes none of the list's room: a
        // glass under the navigation bar, the track's line, the pin's second line, the bar's subtitle.
        case ecranBandeau = "ecran-bandeau"
        case ecranBandeauReplay = "ecran-bandeau-replay"
        case ecranPiste = "ecran-piste"
        case ecranPisteReplay = "ecran-piste-replay"
        case ecranEpingle = "ecran-epingle"
        case ecranEpingleReplay = "ecran-epingle-replay"
        case ecranTitre = "ecran-titre"
        case ecranTitreReplay = "ecran-titre-replay"

        var id: String { rawValue }

        enum Family: String, CaseIterable {
            case liste = "Classement"
            case piste = "Piste"
            case pisteFluide = "Piste fluide"
            case pisteJuste = "Piste juste"
            case pisteRealiste = "Piste réaliste"
            case pistePrecise = "Piste précise"
            case lecteur = "Replay"
            case combinaison = "Combinaisons"
            case tirs = "Tirs et relais"
            case stable = "Classement stable"
            case croisements = "Croisements"
            case horsCourse = "Hors course"
            case finitions = "Finitions"
            case pelotons = "Pelotons"
            case favori = "Favori"
            case ecranFinal = "Écran final"
        }

        var family: Family {
            switch self {
            case .listeUnique, .ordreDeCourse, .pasDeTirFixe: .liste
            case .pisteLineaire, .boucle, .tours: .piste
            case .fluideAllure, .fluidePeloton, .fluideApproche, .fluideReplay: .pisteFluide
            case .justeArrivee, .justeProfil, .justeBande, .justeReplay: .pisteJuste
            case .realisteLisse, .realisteAppris, .realisteAthlete, .realisteTir, .realisteReplay: .pisteRealiste
            case .precisTrainee, .precisCapsule, .precisRepliee, .precisReplay: .pistePrecise
            case .lecteurBarre, .lecteurCompact, .lecteurChapitres: .lecteur
            case .combinaisonA, .combinaisonB, .combinaisonC, .combinaisonD, .combinaisonE, .combinaisonF: .combinaison
            case .piocheEmplacements, .piocheMarquees, .piocheSequence, .relaisEquipes, .relaisRelayeurs, .relaisBande,
                .pasDeTirDense, .individuelMinute:
                .tirs
            case .classementVirtuel, .pointTenu, .basculeDouce: .stable
            case .croisementsEnsemble, .croisementsCascade, .croisementsMarques, .croisementsFenetre: .croisements
            case .horsCourseGlisse, .horsCourseRepli, .horsCourseDistance, .horsCourseBandeau, .horsCourseMesures:
                .horsCourse
            case .finitionTemoin, .finitionReserve, .finitionScene, .finitionBandeau, .finitionRepli,
                .finitionReserveReplay, .finitionSceneReplay, .finitionBandeauReplay, .finitionRepliReplay:
                .finitions
            case .pelotonsTemoin, .pelotonsPlafond, .pelotonsEcran, .pelotonsGroupes, .pelotonsResume: .pelotons
            case .favoriEpingle, .favoriEpingleReplay, .favoriPiste, .favoriPisteReplay, .favoriCapsule,
                .favoriCapsuleReplay, .favoriBloc, .favoriBlocReplay:
                .favori
            case .ecranBandeau, .ecranBandeauReplay, .ecranPiste, .ecranPisteReplay, .ecranEpingle, .ecranEpingleReplay,
                .ecranTitre, .ecranTitreReplay:
                .ecranFinal
            }
        }

        @ViewBuilder var content: some View {
            switch self {
            case .listeUnique: LabListeUnique()
            case .ordreDeCourse: LabOrdreDeCourse()
            case .pasDeTirFixe: LabPasDeTirFixe()
            case .pisteLineaire: LabPisteLineaire()
            case .boucle: LabBoucle()
            case .tours: LabTours()
            case .fluideAllure: LabFluideAllure()
            case .fluidePeloton: LabFluidePeloton()
            case .fluideApproche: LabFluideApproche()
            case .fluideReplay: LabFluideReplay()
            case .justeArrivee: LabJusteScreen(options: .init(profile: false))
            case .justeProfil: LabJusteScreen(options: .init(profile: true))
            case .justeBande: LabJusteScreen(options: .init(profile: true), band: true)
            case .justeReplay: LabJusteScreen(options: .init(profile: true, replay: true))
            case .realisteLisse: LabJusteScreen(options: .init(profile: true, realism: .lisse))
            case .realisteAppris: LabJusteScreen(options: .init(profile: true, realism: .appris))
            case .realisteAthlete: LabJusteScreen(options: .init(profile: true, realism: .athlete))
            case .realisteTir: LabJusteScreen(options: .init(profile: true, realism: .tir))
            case .realisteReplay: LabJusteScreen(options: .init(profile: true, replay: true, realism: .appris))
            case .precisTrainee: LabPreciseScreen(replay: false, mark: .trail)
            case .precisCapsule: LabPreciseScreen(replay: false, mark: .capsule)
            case .precisRepliee: LabPreciseScreen(replay: false, mark: .capsule, folded: true)
            case .precisReplay: LabPreciseScreen(replay: true, mark: .capsule)
            case .lecteurBarre: LabLecteurBarre()
            case .lecteurCompact: LabLecteurCompact()
            case .lecteurChapitres: LabLecteurChapitres()
            case .combinaisonA: LabCombinaisonA()
            case .combinaisonB: LabCombinaisonB()
            case .combinaisonC: LabCombinaisonC()
            case .combinaisonD: LabCombinaisonD()
            case .combinaisonE: LabCombinaisonE()
            case .combinaisonF: LabCombinaisonF()
            case .piocheEmplacements: LabRelayList(rows: .slot, style: .slots, plate: true)
            case .piocheMarquees: LabRelayList(rows: .slot, style: .marked, plate: true)
            case .piocheSequence: LabRelayList(rows: .slot, style: .sequence, plate: true)
            case .relaisEquipes: LabRelayList(rows: .slot, style: .marked)
            case .relaisRelayeurs: LabRelayList(rows: .legs, style: .marked)
            case .relaisBande: LabRelayList(rows: .strip, style: .marked)
            case .pasDeTirDense: LabPasDeTirDense()
            case .individuelMinute: LabIndividuelMinute()
            case .classementVirtuel: LabClassementVirtuel()
            case .pointTenu: LabPointTenu()
            case .basculeDouce: LabBasculeDouce()
            case .croisementsEnsemble: LabCrossings(style: .together)
            case .croisementsCascade: LabCrossings(style: .cascade)
            case .croisementsMarques: LabCrossings(style: .marked)
            case .croisementsFenetre: LabCrossings(style: .window)
            case .horsCourseGlisse: LabHorsCourse(rule: .slide)
            case .horsCourseRepli: LabHorsCourse(rule: .fold)
            case .horsCourseDistance: LabHorsCourse(rule: .distance)
            case .horsCourseBandeau: LabHorsCourse(rule: .banner)
            case .horsCourseMesures: LabHorsCourseMesures()
            case .finitionTemoin: LabFinitionScreen(finition: .temoin)
            case .finitionReserve: LabFinitionScreen(finition: .reserve)
            case .finitionScene: LabFinitionScreen(finition: .scene)
            case .finitionBandeau: LabFinitionScreen(finition: .bandeau)
            case .finitionRepli: LabFinitionScreen(finition: .repli)
            case .finitionReserveReplay: LabFinitionScreen(finition: .reserve, replay: true)
            case .finitionSceneReplay: LabFinitionScreen(finition: .scene, replay: true)
            case .finitionBandeauReplay: LabFinitionScreen(finition: .bandeau, replay: true)
            case .finitionRepliReplay: LabFinitionScreen(finition: .repli, replay: true)
            case .pelotonsTemoin: LabPelotons(style: .reference)
            case .pelotonsPlafond: LabPelotons(style: .cap)
            case .pelotonsEcran: LabPelotons(style: .screen)
            case .pelotonsGroupes: LabPelotons(style: .groups)
            case .pelotonsResume: LabPelotons(style: .summary)
            case .favoriEpingle: LabFavori(style: .pin)
            case .favoriEpingleReplay: LabFavori(style: .pin, replay: true)
            case .favoriPiste: LabFavori(style: .track)
            case .favoriPisteReplay: LabFavori(style: .track, replay: true)
            case .favoriCapsule: LabFavori(style: .capsule)
            case .favoriCapsuleReplay: LabFavori(style: .capsule, replay: true)
            case .favoriBloc: LabFavori(style: .block)
            case .favoriBlocReplay: LabFavori(style: .block, replay: true)
            case .ecranBandeau: LabFinalScreen(replay: false, design: .ecran(.toast))
            case .ecranBandeauReplay: LabFinalScreen(replay: true, design: .ecran(.toast))
            case .ecranPiste: LabFinalScreen(replay: false, design: .ecran(.track))
            case .ecranPisteReplay: LabFinalScreen(replay: true, design: .ecran(.track))
            case .ecranEpingle: LabFinalScreen(replay: false, design: .ecran(.pin))
            case .ecranEpingleReplay: LabFinalScreen(replay: true, design: .ecran(.pin))
            case .ecranTitre: LabFinalScreen(replay: false, design: .ecran(.subtitle))
            case .ecranTitreReplay: LabFinalScreen(replay: true, design: .ecran(.subtitle))
            }
        }
    }

    struct LiveLabView: View {
        let launch: LiveLabLaunch
        @State private var model: LabModel

        /// `--lab-pushed`: the mockup over the gallery, as the app pushes the race screen.
        @State private var path: [LabVariant]

        init(launch: LiveLabLaunch) {
            self.launch = launch
            _model = State(initialValue: LabModel(launch: launch))
            _path = State(initialValue: LiveLabLaunch.pushed ? [launch.variant].compactMap(\.self) : [])
        }

        var body: some View {
            // `--lab-measure` alone measures the estimators rather than showing a mockup (`LabMeasure`);
            // after a mockup's name, it probes what moves on its screen (`LabShiftProbe`).
            if LabMeasure.requested, launch.variant == nil {
                LabMeasureView()
            } else {
                mockups
            }
        }

        private var mockups: some View {
            NavigationStack(path: $path) {
                if let variant = launch.variant, !LiveLabLaunch.pushed {
                    variant.content
                        .navigationTitle(Text(verbatim: model.title))
                        .navigationBarTitleDisplayMode(.inline)
                } else {
                    LabGallery()
                }
            }
            .frame(width: launch.width)
            .environment(model)
            .task { await model.follow() }
        }
    }

    /// Every mockup, by family, to try them by hand.
    private struct LabGallery: View {
        @Environment(LabModel.self) private var model

        var body: some View {
            List {
                ForEach(LabVariant.Family.allCases, id: \.self) { family in
                    Section {
                        ForEach(LabVariant.allCases.filter { $0.family == family }) { variant in
                            NavigationLink(value: variant) {
                                Text(verbatim: variant.rawValue)
                            }
                        }
                    } header: {
                        Text(verbatim: family.rawValue)
                    }
                }
            }
            .navigationTitle(Text(verbatim: "Labo du direct"))
            .navigationDestination(for: LabVariant.self) { variant in
                variant.content
                    .navigationTitle(Text(verbatim: model.title))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        // The race screen's while the race can be followed live, inert.
                        if LiveLabLaunch.pushed {
                            ToolbarItem(placement: .topBarTrailing) {
                                Toggle(isOn: .constant(false)) {
                                    Label {
                                        Text(verbatim: "Activité en direct")
                                    } icon: {
                                        Image(systemName: "dot.radiowaves.left.and.right")
                                    }
                                }
                            }
                        }
                    }
            }
        }
    }

    /// The race's place, start and state, as the race screen's first row shows them.
    struct LabRaceHeader: View {
        /// "En direct", or "Replay" for a race played again.
        var state = "En direct"
        @Environment(LabModel.self) private var model

        var body: some View {
            LabeledContent {
                Text(verbatim: state)
                    .font(.subheadline)
                    .foregroundStyle(state == "En direct" ? .red : .secondary)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    // The flag beside the place: a `Label` here sets its icon above it.
                    Text(verbatim: "🇫🇷 Lac-Blanc")
                    Text(verbatim: model.formatSummary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
#endif
