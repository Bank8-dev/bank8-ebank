// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// Funding attribution for a purchase (APP-5).
//
// The pure half: a draw's `tranche` key (what the credit engine's waterfall
// picked) becomes the customer's words. No I/O, no clock.
//
// The engine's waterfall is two tranches: `grace` (the short-term allowance,
// granted before the pledged collateral is touched) and `collateral` (the
// line backed by the assets the customer pledged). A key this helper does not
// know is described as the line's own funding rather than shown raw.

/// The plain-words funding source for one purchase's tranche key.
String fundingSourceLabel(String? tranche) {
  switch ((tranche ?? '').trim().toLowerCase()) {
    case 'grace':
      return 'Your short-term allowance';
    case 'collateral':
      return 'Your line, backed by the assets you pledged';
    case '':
      return 'Your line';
    default:
      return 'Your line';
  }
}

/// The one-sentence explanation of what the funding source means.
String fundingSourceExplanation(String? tranche) {
  switch ((tranche ?? '').trim().toLowerCase()) {
    case 'grace':
      return 'This purchase came out of the small allowance that does not use '
          'the collateral behind your line.';
    case 'collateral':
      return 'This purchase drew on your line, which is backed by the assets '
          'you pledged.';
    default:
      return 'This purchase drew on your line.';
  }
}

/// Whether a draw's funding source is the collateral-backed tranche.
bool isCollateralFunded(String? tranche) =>
    (tranche ?? '').trim().toLowerCase() == 'collateral';
