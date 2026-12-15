import assert from 'node:assert/strict';

const seed = 20261215;
const peoplePerPersona = 1000;
const policy = { welcome: 100, reply: 5, mission: 5, attendance: 30, memory: 10, repeat: 20, hold: 20,
  weekly: [{ cost: 20, cooldown: 1 }, { cost: 40, cooldown: 3 }] };
const personas = {
  first_meeting: { firstOnly: true, meeting: 0.12, show: 0.92, conversation: 0.35, mission: 0.20, memory: 0.60, repeat: 0, retry: 0.02 },
  regular: { meeting: 0.09, show: 0.96, conversation: 0.55, mission: 0.31, memory: 0.56, repeat: 0.50, retry: 0.03 },
  mission_first: { meeting: 0.015, show: 0.90, conversation: 0.40, mission: 0.83, memory: 0.20, repeat: 0.15, retry: 0.02 },
  frequent_reconsideration: { meeting: 0.01, show: 0.80, conversation: 0.24, mission: 0.18, memory: 0.22, repeat: 0.10, retry: 0.70 },
  irregular_attendance: { meeting: 0.09, show: 0.25, conversation: 0.27, mission: 0.13, memory: 0.15, repeat: 0.15, retry: 0.08 },
  inactive: { meeting: 0, show: 0, conversation: 0, mission: 0, memory: 0, repeat: 0, retry: 0 },
};

function randomSequence(initialState) {
  let state = initialState;
  return () => {
    state = (Math.imul(1664525, state) + 1013904223) >>> 0;
    return state / 4294967296;
  };
}

function simulate(persona, random) {
  let balance = policy.welcome;
  let issued = balance;
  let burned = 0;
  let escrowed = 0;
  let returned = 0;
  let missedDeposit = 0;
  let missedSearch = 0;
  let searches = [];
  let available = 0;
  let activePlan;
  let round = 0;
  let met = 0;
  let requested = 0;
  let replied = false;
  let completedMission = false;
  const snapshots = [];

  function award(amount) {
    balance += amount;
    issued += amount;
  }

  for (let day = 0; day < 90; day++) {
    if (activePlan?.day === day) {
      if (activePlan.show) {
        returned += policy.hold;
        balance += policy.hold;
        award(policy.attendance);
        if (random() < persona.memory) award(policy.memory);
        if (met > 0 && random() < persona.repeat) award(policy.repeat);
        met++;
      } else {
        burned += policy.hold;
      }
      activePlan = undefined;
    }

    if (day % 14 === 0) {
      round++;
      replied = false;
      completedMission = false;
    }
    if (!replied && random() < persona.conversation / 7) {
      replied = true;
      award(policy.reply);
    }
    if (!completedMission && random() < persona.mission / 7) {
      completedMission = true;
      award(policy.mission);
    }
    if (!activePlan && !(persona.firstOnly && met > 0) && random() < persona.meeting) {
      if (balance < policy.hold) missedDeposit++;
      else {
        balance -= policy.hold;
        escrowed += policy.hold;
        activePlan = { day: day + 2, show: random() < persona.show };
      }
    }

    searches = searches.filter((previous) => day - previous < 7);
    const terms = policy.weekly[searches.length];
    // Each modeled search already has a live candidate and both teammates' agreement.
    if (terms && day >= available && random() < persona.retry) {
      if (balance < terms.cost) missedSearch++;
      else {
        balance -= terms.cost;
        burned += terms.cost;
        requested++;
        searches.push(day);
        available = day + terms.cooldown;
      }
    }
    assert.ok(round > 0 && balance >= 0);
    assert.equal(balance + burned + (activePlan ? policy.hold : 0), issued);
    if (day === 29 || day === 89) snapshots.push({ balance, issued, burned, escrowed, returned, missedDeposit, missedSearch, requested });
  }
  return snapshots;
}

function summarize(values) {
  const balances = values.map(({ balance }) => balance).sort((a, b) => a - b);
  const sum = (field) => values.reduce((total, row) => total + row[field], 0);
  const ratio = (predicate) => values.filter(predicate).length / values.length;
  return {
    average: +(sum('balance') / values.length).toFixed(2),
    median: (balances[values.length / 2 - 1] + balances[values.length / 2]) / 2,
    issued: sum('issued'), burned: sum('burned'), escrowed: sum('escrowed'), returned: sum('returned'),
    depositShortagePct: +(100 * ratio((row) => row.missedDeposit > 0)).toFixed(2),
    searchShortagePct: +(100 * ratio((row) => row.missedSearch > 0)).toFixed(2),
    averagePaidSearches: +(sum('requested') / values.length).toFixed(2),
  };
}

const random = randomSequence(seed);
const result = Object.fromEntries(Object.entries(personas).map(([name, persona]) => {
  const samples = Array.from({ length: peoplePerPersona }, () => simulate(persona, random));
  return [name, Object.fromEntries([30, 90].map((days, index) => [days, summarize(samples.map((row) => row[index]))]))];
}));
console.log(JSON.stringify({ seed, peoplePerPersona, policy, result }, null, 2));
