// Some newer APIs use the original integration baseline as their legacy panel.
const previousBaseRoot = bool.hasEnvironment('FLS_PAIR_CANDIDATE_SHA')
    ? 'FLS_PAIR_BASE_LEGACY_ROOT'
    : 'FLS_PAIR_ROOT';
