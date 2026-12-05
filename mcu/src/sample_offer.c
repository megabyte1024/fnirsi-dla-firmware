/*
 * SPDX-License-Identifier: MIT
 */

#include "sample_offer.h"

#include "data_path.h"

void sample_offer_arm(struct SampleOffer* offer, uint8_t packets, uint32_t control_at_arm) {
  offer->packets = packets;
  offer->control = control_at_arm;
}

int sample_offer_done(struct SampleOffer* offer, uint32_t control_now, uint8_t* packets_left) {
  if (offer->packets == 0) return 0;
  *packets_left = data_packets_left(offer->packets, offer->control, control_now);
  offer->packets = 0;
  return 1;
}

void sample_offer_clear(struct SampleOffer* offer, uint32_t control_now, SampleOfferGiveBack give_back) {
  uint8_t left;
  if (sample_offer_done(offer, control_now, &left) && give_back != 0) give_back(left);
}

int sample_offer_armed(const struct SampleOffer* offer) { return offer->packets != 0; }
