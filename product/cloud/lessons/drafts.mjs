// DRAFTS, not approved lessons. New exercises written for the player, following the objectives of the
// RLS-07 teacher guide (AR-245). A Romanian teacher must check them. The server opens them only for
// demo organisations. A changed draft needs a new version number, because results are tied to a version.
const GUIDE = '1J6sxjzpdjR55iESlq8wtrJBldwUGGftJ4tASsYC8RD8';
const choose = type => (id, skill, prompt, choices, correctAnswer, feedbackRetry, audioText) => ({
  id, type, skill, difficulty: 1, prompt, ...(audioText ? { audioText } : {}), choices, correctAnswer,
  feedbackCorrect: 'Corect.', feedbackRetry, evidenceClass: { listen_choose: 'listening_recognition', scenario_choose: 'functional_selection', read_choose: 'reading_functional' }[type]
});
const listen = choose('listen_choose'), situation = choose('scenario_choose'), read = choose('read_choose');
const order = (id, skill, words, feedbackRetry) => ({
  id, type: 'order_words', skill, difficulty: 1, prompt: 'Pune cuvintele în ordine.', tokens: words.split(' '),
  scoringRule: { kind: 'all_of', answers: words.split(' ') }, feedbackCorrect: `Corect: ${words}.`, feedbackRetry, evidenceClass: 'phrase_construction'
});
const repeat = (id, skill, audioText) => ({
  id, type: 'listen_repeat', skill, difficulty: 1, prompt: `Ascultă și repetă: „${audioText}”`, audioText,
  scoringRule: { kind: 'human_review' }, teacherReviewRequired: true, evidenceClass: 'speaking_submission'
});
const checkpoint = (id, skill, rows) => ({
  id, type: 'checkpoint', skill, difficulty: 2, prompt: 'Verificare: alege răspunsul potrivit pentru fiecare situație.',
  scenarios: rows.map(([text, choices, answer]) => ({ text, choices, answer })),
  scoringRule: { kind: 'min_correct', answers: rows.map(r => r[2]), minCorrect: 2 },
  feedbackCorrect: 'Verificare trecută.', feedbackRetry: 'Citește din nou situațiile și mai încearcă.', evidenceClass: 'checkpoint'
});
const draft = (name, title, outcome, items) => ({
  lessonId: `RLS07-${name}`, contentVersion: `rpm-rls07-${name.toLowerCase()}@0.1.0-draft.1`,
  source: { lane: 'RLS-07', audience: '16+', level: 'preA1', artifactIds: [GUIDE], sourceObserved: '2026-12-29' }, title, outcome, items
});

export const drafts = [
  draft('P0-COMMANDS-01', 'Înțeleg ce îmi cere profesorul', 'Recunoaște cererile simple folosite la curs și răspunde prin acțiunea potrivită.', [
    listen('E01', 'classroom_commands', 'Ascultă și alege ce auzi.', ['Priviți.', 'Ascultați.', 'Repetați.'], 'Ascultați.', 'Ascultă din nou începutul cuvântului.', 'Ascultați.'),
    situation('E02', 'classroom_commands', 'Profesorul spune: „Priviți tabla.” Ce faci?', ['Mă uit la tablă.', 'Scriu numele.', 'Închid caietul.'], 'Mă uit la tablă.', '„Priviți” înseamnă „uitați-vă”.'),
    listen('E03', 'classroom_commands', 'Ascultă și alege ce faci.', ['Închid cartea.', 'Citesc cartea.', 'Arăt cartea.'], 'Arăt cartea.', 'Profesorul vrea să vadă cartea.', 'Arătați cartea.'),
    order('E04', 'phrase_construction', 'REPETAȚI ÎNCĂ O DATĂ', 'Prima este cererea: REPETAȚI.'),
    situation('E05', 'classroom_commands', 'Profesorul spune: „Deschideți caietul.” Ce faci?', ['Închid caietul.', 'Deschid caietul.', 'Caut un pix.'], 'Deschid caietul.', '„A deschide” este opusul lui „a închide”.'),
    repeat('E06', 'speaking_help', 'Puteți repeta, vă rog?'),
    read('E07', 'reading_instruction', 'Citești pe foaie: „Alegeți răspunsul.” Ce faci?', ['Ascult un dialog.', 'Închid caietul.', 'Aleg un răspuns.'], 'Aleg un răspuns.', 'Caută același cuvânt: „alegeți”.'),
    checkpoint('E08', 'commands_checkpoint', [
      ['Profesorul spune: „Ascultați.”', ['Ascult.', 'Scriu.'], 'Ascult.'],
      ['Profesorul spune: „Scrieți numele.”', ['Arăt cartea.', 'Scriu numele.'], 'Scriu numele.'],
      ['Profesorul spune: „Închideți cartea.”', ['Închid cartea.', 'Deschid cartea.'], 'Închid cartea.']])
  ]),
  draft('P0-PAGE-01', 'Găsesc locul pe pagină', 'Găsește pe pagină locul indicat prin sus, jos, stânga, dreapta și rând.', [
    listen('E01', 'page_position', 'Ascultă și alege ce auzi.', ['Jos.', 'Sus.', 'Aici.'], 'Sus.', 'Ascultă din nou prima literă.', 'Sus.'),
    situation('E02', 'page_position', 'Titlul este la începutul paginii. Unde este titlul?', ['Jos.', 'La mijloc.', 'Sus.'], 'Sus.', 'Pagina începe de sus.'),
    listen('E03', 'page_position', 'Ascultă și alege locul.', ['Jos, la stânga.', 'Sus, la stânga.', 'Jos, la dreapta.'], 'Jos, la stânga.', 'Ascultă două informații: sus sau jos, apoi stânga sau dreapta.', 'Scrieți jos, la stânga.'),
    order('E04', 'phrase_construction', 'DESCHIDEȚI LA PAGINA CINCI', 'Prima este cererea: DESCHIDEȚI.'),
    situation('E05', 'functional_help', 'Nu găsești locul pentru răspuns. Ce spui?', ['Am terminat.', 'Unde scriu?', 'Este sus.'], 'Unde scriu?', 'Ai nevoie de o întrebare despre loc.'),
    repeat('E06', 'speaking_help', 'La ce pagină suntem?'),
    read('E07', 'reading_instruction', 'Citești: „Semnați jos, la dreapta.” Unde semnezi?', ['Sus, la dreapta.', 'Jos, la dreapta.', 'Jos, la stânga.'], 'Jos, la dreapta.', 'Verifică amândouă cuvintele: „jos” și „dreapta”.'),
    checkpoint('E08', 'page_checkpoint', [
      ['Citești: „Scrieți pe primul rând.” Unde scrii?', ['Pe rândul 1.', 'Pe rândul 3.'], 'Pe rândul 1.'],
      ['Pagina se termină aici. Unde ești?', ['Sus.', 'Jos.'], 'Jos.'],
      ['Vrei să afli pagina. Ce spui?', ['La ce pagină suntem?', 'Am terminat.'], 'La ce pagină suntem?']])
  ]),
  draft('P0-TOOLS-01', 'Cer lucrurile pentru curs', 'Recunoaște lucrurile folosite la curs și cere politicos ce îi lipsește.', [
    listen('E01', 'course_objects', 'Ascultă și alege ce auzi.', ['Carte.', 'Creion.', 'Caiet.'], 'Caiet.', 'Ascultă din nou sfârșitul cuvântului.', 'Caiet.'),
    situation('E02', 'course_objects', 'Vrei să ștergi ce ai scris cu creionul. Ce îți trebuie?', ['O gumă.', 'O carte.', 'Un pix.'], 'O gumă.', 'Cu guma ștergi creionul.'),
    listen('E03', 'listening_intent', 'Ascultă și alege ce vrea persoana.', ['Vrea o carte.', 'Vrea un pix.', 'Vrea o gumă.'], 'Vrea un pix.', 'Ascultă ultimul cuvânt.', 'Am nevoie de un pix.'),
    order('E04', 'phrase_construction', 'AM NEVOIE DE UN CREION', 'Începe cu AM NEVOIE.'),
    situation('E05', 'functional_request', 'Nu ai pix. Ce spui?', ['Am terminat.', 'Unde este pagina?', 'Îmi dați un pix, vă rog?'], 'Îmi dați un pix, vă rog?', 'Alege cererea politicoasă.'),
    repeat('E06', 'speaking_request', 'Îmi dați un pix, vă rog?'),
    read('E07', 'reading_instruction', 'Citești: „Aduceți caietul și creionul.” Ce aduci?', ['Cartea și pixul.', 'Caietul și creionul.', 'Caietul și guma.'], 'Caietul și creionul.', 'Sunt două lucruri. Verifică-le pe amândouă.'),
    checkpoint('E08', 'objects_checkpoint', [
      ['Ai nevoie de ceva pentru citit.', ['O carte.', 'O gumă.'], 'O carte.'],
      ['Ai nevoie de ceva pentru scris.', ['Un pix.', 'O gumă.'], 'Un pix.'],
      ['Ceri un caiet.', ['Am terminat caietul.', 'Îmi dați un caiet, vă rog?'], 'Îmi dați un caiet, vă rog?']])
  ]),
  draft('P3-SIGNS-01', 'Semne și locuri', 'Recunoaște semne frecvente și întreabă unde este un loc.', [
    listen('E01', 'sign_recognition', 'Ascultă și alege semnul.', ['INTRARE', 'IEȘIRE', 'FARMACIE'], 'IEȘIRE', 'Ascultă din nou începutul cuvântului.', 'Ieșire.'),
    situation('E02', 'sign_recognition', 'Vrei să intri în clădire. Ce semn cauți?', ['IEȘIRE', 'STOP', 'INTRARE'], 'INTRARE', '„A intra” și „intrare” seamănă.'),
    listen('E03', 'listening_directions', 'Ascultă. Unde este farmacia?', ['La dreapta.', 'La stânga.', 'Înainte.'], 'La dreapta.', 'Ascultă ultimul cuvânt.', 'Farmacia este la dreapta.'),
    order('E04', 'phrase_construction', 'UNDE ESTE STAȚIA DE AUTOBUZ', 'Întrebarea începe cu UNDE.'),
    situation('E05', 'places', 'Ai nevoie de medicamente. Unde mergi?', ['La metrou.', 'La farmacie.', 'În stația de autobuz.'], 'La farmacie.', 'Medicamentele se cumpără de la farmacie.'),
    repeat('E06', 'speaking_directions', 'Scuzați, unde este ieșirea?'),
    read('E07', 'sign_reading', 'Vezi semnul STOP. Ce faci?', ['Merg mai repede.', 'Intru.', 'Mă opresc.'], 'Mă opresc.', 'STOP îți cere să nu mai mergi.'),
    checkpoint('E08', 'signs_checkpoint', [
      ['Vrei să ieși din clădire.', ['IEȘIRE', 'INTRARE'], 'IEȘIRE'],
      ['Mergi la un bolnav internat.', ['FARMACIE', 'SPITAL'], 'SPITAL'],
      ['Nu știi unde este metroul.', ['Unde este metroul?', 'Am terminat.'], 'Unde este metroul?']])
  ]),
  draft('P5-SCHEDULE-01', 'Citesc programul de lucru', 'Găsește ziua și ora într-un program simplu și întreabă când începe lucrul.', [
    listen('E01', 'listening_time', 'Ascultă și alege ziua și ora.', ['Luni, 8:00', 'Joi, 8:00', 'Luni, 18:00'], 'Luni, 8:00', 'Ascultă întâi ziua, apoi ora.', 'Luni, la ora opt.'),
    situation('E02', 'schedule_reading', 'Programul este 8:00–16:00. La ce oră începi?', ['16:00', '12:00', '8:00'], '8:00', 'Prima oră arată începutul.'),
    listen('E03', 'listening_time', 'Ascultă. La ce oră este pauza?', ['10:00', '12:00', '20:00'], '12:00', 'Ascultă din nou ora.', 'Pauza este la ora douăsprezece.'),
    order('E04', 'phrase_construction', 'LA CE ORĂ ESTE PAUZA', 'Întrebarea începe cu LA CE ORĂ.'),
    situation('E05', 'functional_question', 'Vrei să afli ora de început pentru mâine. Ce spui?', ['La ce oră încep mâine?', 'Unde este pauza?', 'Am terminat azi.'], 'La ce oră încep mâine?', 'Ai nevoie de o întrebare despre oră.'),
    repeat('E06', 'speaking_time', 'Încep luni, la ora opt.'),
    read('E07', 'schedule_reading', 'Citești: „Marți: liber. Miercuri: 14:00–22:00.” Când lucrezi?', ['Marți.', 'Miercuri.', 'Marți și miercuri.'], 'Miercuri.', '„Liber” înseamnă că nu lucrezi.'),
    checkpoint('E08', 'schedule_checkpoint', [
      ['Program: 7:00–15:00. Când termini?', ['7:00', '15:00'], '15:00'],
      ['Program: „Vineri: liber.” Lucrezi vineri?', ['Nu.', 'Da.'], 'Nu.'],
      ['Azi este luni. Ce zi este mâine?', ['Duminică.', 'Marți.'], 'Marți.']])
  ]),
  // General language practice only. It does not replace the employer's workplace safety training.
  draft('P9-WORK-01', 'Înțeleg o instrucțiune scurtă la muncă', 'Urmează două sau trei cereri simple, în ordine, și cere lămuriri.', [
    listen('E01', 'work_instruction', 'Ascultă și alege ce faci.', ['Iau mănușile.', 'Spăl mănușile.', 'Caut cutia.'], 'Iau mănușile.', 'Ascultă primul cuvânt.', 'Luați mănușile.'),
    situation('E02', 'work_sequence', 'Șeful spune: „Întâi spălați-vă pe mâini, apoi intrați.” Ce faci întâi?', ['Intru.', 'Mă spăl pe mâini.', 'Plec acasă.'], 'Mă spăl pe mâini.', '„Întâi” arată prima acțiune.'),
    listen('E03', 'work_instruction', 'Ascultă și alege ce faci.', ['Deschid cutia.', 'Duc cutia sus.', 'Pun cutia jos.'], 'Pun cutia jos.', 'Ascultă ultimul cuvânt.', 'Puneți cutia jos.'),
    order('E04', 'phrase_construction', 'NU AM ÎNȚELES INSTRUCȚIUNEA', 'Începe cu NU AM.'),
    situation('E05', 'functional_help', 'Nu ai înțeles instrucțiunea. Ce spui?', ['Am terminat.', 'Bine, am înțeles.', 'Nu am înțeles. Puteți repeta?'], 'Nu am înțeles. Puteți repeta?', 'Spune că nu ai înțeles și cere repetarea.'),
    repeat('E06', 'speaking_work', 'Am terminat. Ce fac acum?'),
    read('E07', 'work_sequence', 'Citești: „1. Opriți aparatul. 2. Curățați masa. 3. Anunțați șeful.” Ce faci după ce oprești aparatul?', ['Curăț masa.', 'Anunț șeful.', 'Pornesc aparatul.'], 'Curăț masa.', 'Caută pasul 2.'),
    checkpoint('E08', 'work_checkpoint', [
      ['„Întâi citiți, apoi semnați.” Ce faci întâi?', ['Semnez.', 'Citesc.'], 'Citesc.'],
      ['Ai terminat lucrul primit.', ['Am terminat. Ce fac acum?', 'Nu am înțeles.'], 'Am terminat. Ce fac acum?'],
      ['Nu știi care este pasul următor.', ['Este liber.', 'Ce fac după aceea?'], 'Ce fac după aceea?']])
  ])
];
