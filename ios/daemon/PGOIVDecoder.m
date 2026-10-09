#import "PGOIVDecoder.h"
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <math.h>
#import <stdlib.h>

typedef struct { int r, g, b; } PGORGB;
typedef struct { int y, support; } PGORowPeak;
typedef struct { double first, second; } PGOTickPair;

typedef struct {
    int width, height;
    uint8_t *pixels;
} PGOFrame;

static NSError *PGOIVError(NSInteger code, NSString *reason) {
    return [NSError errorWithDomain:@"PGOIVDecoder" code:code
                          userInfo:@{NSLocalizedDescriptionKey: reason}];
}

static inline PGORGB PGOPixel(PGOFrame frame, int x, int y) {
    if (x < 0 || y < 0 || x >= frame.width || y >= frame.height) return (PGORGB){0, 0, 0};
    const uint8_t *p = frame.pixels + 4 * ((size_t)y * frame.width + x);
    return (PGORGB){p[0], p[1], p[2]};
}

static inline BOOL PGOFill(PGORGB p) {
    BOOL red = p.r >= 165 && p.r <= 245 && p.r - p.g >= 48 && p.r - p.b >= 38;
    BOOL gold = p.r >= 175 && p.g >= 105 && p.g <= 205 && p.b <= 155 &&
                p.r - p.g >= 34 && p.g - p.b >= 34;
    return red || gold;
}

static inline BOOL PGOGray(PGORGB p) {
    int lo = MIN(p.r, MIN(p.g, p.b));
    int hi = MAX(p.r, MAX(p.g, p.b));
    int sum = p.r + p.g + p.b;
    return sum >= 540 && sum <= 726 && hi - lo <= 15;
}

static inline BOOL PGOTrack(PGORGB p) { return PGOFill(p) || PGOGray(p); }

static int PGOCompareDouble(const void *a, const void *b) {
    double aa = *(const double *)a, bb = *(const double *)b;
    return (aa > bb) - (aa < bb);
}

static double PGOMedianDouble(double *values, int count) {
    qsort(values, count, sizeof(double), PGOCompareDouble);
    return count % 2 ? values[count / 2] : (values[count / 2 - 1] + values[count / 2]) / 2.0;
}

static int PGORowSupport(PGOFrame frame, int y) {
    int from = (int)round(frame.width * 0.087);
    int to = (int)round(frame.width * 0.355);
    int result = 0;
    for (int x = from; x <= to; x++) result += PGOTrack(PGOPixel(frame, x, y));
    return result;
}

static BOOL PGOSelectRows(PGOFrame frame, BOOL compactLayout, int rows[3]) {
    // Match the desktop detector's complete-track support and even spacing.
    // The compact Stage Manager card used by Pokémon GO 0.3xx places the
    // attack row near 0.64 of the 512x683 preview, while the older full-height
    // card starts near 0.77. Scan the union; the strict three-row spacing,
    // divider geometry, cell and endpoint agreement still authorize output.
    int start = (int)round(frame.height * 0.60);
    int end = (int)round(frame.height * 0.91);
    int threshold = (int)ceil(((int)round(frame.width * 0.355) -
                                (int)round(frame.width * 0.087) + 1) * 0.24);
    double span = (int)round(frame.width * 0.355) - (int)round(frame.width * 0.087) + 1;
    PGORowPeak peaks[64];
    int peakCount = 0;
    int groupCount = 0, lastActive = -100, bestY = -1, bestSupport = -1;
    for (int y = start; y <= end; y++) {
        int support = PGORowSupport(frame, y);
        if (support < threshold) continue;
        if (y - lastActive > 2) {
            if (groupCount >= 3 && peakCount < 64)
                peaks[peakCount++] = (PGORowPeak){bestY, bestSupport};
            groupCount = 0; bestY = y; bestSupport = support;
        }
        groupCount++;
        lastActive = y;
        if (support > bestSupport) { bestSupport = support; bestY = y; }
    }
    if (groupCount >= 3 && peakCount < 64) peaks[peakCount++] = (PGORowPeak){bestY, bestSupport};
    double bestCost = HUGE_VAL;
    BOOL found = NO;
    if (getenv("PGO_IV_DEBUG")) {
        fprintf(stderr, "peaks:");
        for (int i = 0; i < peakCount; i++) fprintf(stderr, " %d:%d", peaks[i].y, peaks[i].support);
        fprintf(stderr, "\n");
    }
    for (int i = 0; i < peakCount; i++) for (int j = i + 1; j < peakCount; j++)
        for (int k = j + 1; k < peakCount; k++) {
            double gapA = peaks[j].y - peaks[i].y;
            double gapB = peaks[k].y - peaks[j].y;
            if (gapA < frame.height * 0.035 || gapA > frame.height * 0.070 ||
                gapB < frame.height * 0.035 || gapB > frame.height * 0.070) continue;
            double weakPenalty = (MAX(0.0, span * 0.70 - peaks[i].support) +
                                  MAX(0.0, span * 0.70 - peaks[j].support) +
                                  MAX(0.0, span * 0.70 - peaks[k].support)) / span;
            // Two calibrated card layouts exist. Decode the compact layout
            // first and fall back to classic only if its divider geometry
            // fails. Otherwise lower panel lines at the classic coordinates
            // can outscore the genuine compact attack/defense/HP trio.
            double expected[3] = {
                frame.height * (compactLayout ? 0.644 : 0.766),
                frame.height * (compactLayout ? 0.691 : 0.816),
                frame.height * (compactLayout ? 0.736 : 0.865),
            };
            double deviations[3] = {fabs(peaks[i].y - expected[0]),
                                    fabs(peaks[j].y - expected[1]),
                                    fabs(peaks[k].y - expected[2])};
            if (deviations[0] > frame.height * 0.040 ||
                deviations[1] > frame.height * 0.040 ||
                deviations[2] > frame.height * 0.040) continue;
            double position = deviations[0] + deviations[1] + deviations[2];
            double cost = fabs(gapA - frame.height * 0.052) +
                          fabs(gapB - frame.height * 0.052) + 2.0 * fabs(gapA - gapB) +
                          weakPenalty + 0.5 * position;
            if (cost < bestCost) {
                bestCost = cost;
                rows[0] = peaks[i].y;
                rows[1] = peaks[j].y;
                rows[2] = peaks[k].y;
                found = YES;
            }
        }
    return found;
}

static int PGOTicksAtY(PGOFrame frame, int y, PGOTickPair *pair) {
    int from = (int)round(frame.width * 0.13);
    int to = (int)round(frame.width * 0.40);
    int maxGap = MAX(10, (int)round(frame.width * 0.012));
    double gaps[64];
    int gapCount = 0;
    int x = from;
    while (x <= to) {
        if (PGOTrack(PGOPixel(frame, x, y))) { x++; continue; }
        int first = x;
        while (x <= to && !PGOTrack(PGOPixel(frame, x, y))) x++;
        int last = x - 1;
        // The Stage Manager 512px preview compresses one divider to a single
        // dark pixel on real iPad frames; synthetic tracks retain two pixels.
        if (first > from && x <= to && last - first + 1 >= 1 &&
            last - first + 1 <= maxGap && gapCount < 64)
            gaps[gapCount++] = (first + last) / 2.0;
    }
    double best = HUGE_VAL;
    BOOL found = NO;
    for (int i = 0; i < gapCount; i++) for (int j = i + 1; j < gapCount; j++) {
        double distance = gaps[j] - gaps[i];
        if (distance < frame.width * 0.07 || distance > frame.width * 0.13) continue;
        double left = gaps[i] - distance, right = gaps[j] + distance - 1;
        if (left < frame.width * 0.06 || left > frame.width * 0.15 ||
            right < frame.width * 0.32 || right > frame.width * 0.49) continue;
        double cost = fabs(left / frame.width - 0.10) + fabs(right / frame.width - 0.36);
        if (cost < best) { best = cost; *pair = (PGOTickPair){gaps[i], gaps[j]}; found = YES; }
    }
    return found;
}

static BOOL PGOGeometry(PGOFrame frame, int rows[3], double *left, double *right, double *confidence) {
    double first[15], second[15];
    int count = 0;
    for (int row = 0; row < 3; row++) for (int y = rows[row] - 2; y <= rows[row] + 2; y++) {
        PGOTickPair pair;
        if (PGOTicksAtY(frame, y, &pair)) {
            first[count] = pair.first; second[count] = pair.second; count++;
        }
    }
    if (count < 6) return NO;
    double firstSorted[15], secondSorted[15];
    memcpy(firstSorted, first, sizeof(double) * count);
    memcpy(secondSorted, second, sizeof(double) * count);
    double f = PGOMedianDouble(firstSorted, count), s = PGOMedianDouble(secondSorted, count);
    if (s <= f) return NO;
    int inliers = 0;
    for (int i = 0; i < count; i++)
        if (MAX(fabs(first[i] - f), fabs(second[i] - s)) <= 2.5) inliers++;
    if (inliers < (int)ceil(count * 0.80)) return NO;
    *left = f - (s - f);
    *right = s + (s - f) - 1;
    double span = *right - *left + 1;
    if (span < frame.width * 0.22 || span > frame.width * 0.38) return NO;
    *confidence = (double)inliers / count;
    return YES;
}

static BOOL PGOCellValue(PGOFrame frame, int row, double left, double right, int *value, double *confidence) {
    double unit = (right - left + 1.0) / 15.0;
    if (unit <= 4) return NO;
    int radius = MAX(1, (int)round(unit * 0.12));
    double scores[15];
    for (int cell = 0; cell < 15; cell++) {
        int center = (int)round(left + (cell + 0.5) * unit);
        double slices[5];
        for (int dy = -2; dy <= 2; dy++) {
            int filled = 0;
            for (int x = center - radius; x <= center + radius; x++)
                filled += PGOFill(PGOPixel(frame, x, row + dy));
            slices[dy + 2] = (double)filled / (radius * 2 + 1);
        }
        qsort(slices, 5, sizeof(double), PGOCompareDouble);
        scores[cell] = slices[3]; // median of the three strongest slices
    }
    int prefix = 0;
    while (prefix < 15 && scores[prefix] >= 0.60) prefix++;
    for (int cell = prefix; cell < 15; cell++) if (scores[cell] >= 0.60) return NO;
    double margin = 1.0;
    for (int cell = 0; cell < 15; cell++) {
        if (cell < prefix && scores[cell] < 0.78) return NO;
        if (cell >= prefix && scores[cell] > 0.22) return NO;
        double signedMargin = cell < prefix ? scores[cell] - 0.5 : 0.5 - scores[cell];
        margin = MIN(margin, signedMargin / 0.28);
    }
    *value = prefix;
    *confidence = MAX(0.0, MIN(1.0, margin));
    return YES;
}

static BOOL PGOEndpointValue(PGOFrame frame, int row, double left, double right, int *value, double *confidence) {
    double span = right - left + 1.0;
    int start = MAX(0, (int)floor(left - 3));
    int end = MIN(frame.width - 1, (int)ceil(right + 3));
    int endpoints[7], counts[7], sliceY[7], slices = 0, strongest = 0;
    for (int y = row - 3; y <= row + 3; y++) {
        int found = 0, endpoint = -1;
        for (int x = start; x <= end; x++) if (PGOFill(PGOPixel(frame, x, y))) {
            found++; endpoint = x;
        }
        if (found) {
            endpoints[slices] = endpoint; counts[slices] = found;
            sliceY[slices] = y; slices++;
            strongest = MAX(strongest, found);
        }
    }
    if (!slices) { *value = 0; *confidence = 1.0; return YES; }
    int weights[16] = {0}, total = 0, kept = 0;
    double raw[7]; int votes[7];
    double medianValues[7]; int strong = 0;
    for (int i = 0; i < slices; i++)
        if (counts[i] >= MAX(2, (int)ceil(strongest * 0.60))) medianValues[strong++] = endpoints[i];
    if (!strong) return NO;
    double medianEndpoint = PGOMedianDouble(medianValues, strong);
    for (int i = 0; i < slices; i++) {
        if (counts[i] < MAX(2, (int)ceil(strongest * 0.60)) ||
            fabs(endpoints[i] - medianEndpoint) > MAX(2.0, span / 15.0 * 0.55)) continue;
        raw[kept] = 15.0 * (endpoints[i] - left + 1.0) / span;
        votes[kept] = MAX(0, MIN(15, (int)round(raw[kept])));
        int distance = abs(sliceY[i] - row);
        int weight = (int[]){6, 4, 2, 1}[MIN(distance, 3)];
        weights[votes[kept]] += weight;
        total += weight;
        kept++;
    }
    if (kept < MIN(3, strong) || !total) return NO;
    int winner = 0;
    for (int n = 1; n <= 15; n++) if (weights[n] > weights[winner]) winner = n;
    if (weights[winner] < (int)ceil(total * 0.75)) return NO;
    double winners[7]; int winnerCount = 0;
    for (int i = 0; i < kept; i++) if (votes[i] == winner) winners[winnerCount++] = raw[i];
    double residual = fabs(PGOMedianDouble(winners, winnerCount) - winner);
    if (residual > 0.24) return NO;
    *value = winner;
    *confidence = (double)weights[winner] / total * (0.96 + 0.04 * MAX(0.0, 1.0 - residual / 0.5));
    return YES;
}

// Stage Manager keeps the MCP capture in the fixed portrait coordinate space
// even though Pokémon GO is rendered landscape-left inside a movable window.
// In that representation the three appraisal tracks are vertical, ordered
// stamina/defense/attack from left to right.  Keep this decoder separate from
// the calibrated full-screen path so neither layout weakens the other's
// geometric checks.
static int PGOVerticalSupport(PGOFrame frame, int x, int from, int to) {
    int result = 0;
    for (int y = from; y <= to; y++) result += PGOTrack(PGOPixel(frame, x, y));
    return result;
}

static BOOL PGOSelectVerticalTracks(PGOFrame frame, int tracks[3]) {
    int xStart = (int)round(frame.width * 0.18);
    int xEnd = (int)round(frame.width * 0.40);
    int yStart = (int)round(frame.height * 0.27);
    int yEnd = (int)round(frame.height * 0.48);
    int threshold = (int)ceil((yEnd - yStart + 1) * 0.45);
    typedef struct { int first, last, center, support; } PGOColumnGroup;
    PGOColumnGroup groups[32];
    int groupCount = 0;
    int first = -1, last = -1, bestX = -1, bestSupport = -1;
    for (int x = xStart; x <= xEnd + 1; x++) {
        int support = x <= xEnd ? PGOVerticalSupport(frame, x, yStart, yEnd) : 0;
        if (support >= threshold) {
            if (first < 0) first = x;
            last = x;
            if (support > bestSupport) { bestSupport = support; bestX = x; }
            continue;
        }
        if (first >= 0) {
            if (last - first + 1 >= MAX(3, (int)round(frame.width * 0.004)) &&
                groupCount < 32) {
                // The strongest column can move toward the filled endpoint;
                // the center of the track thickness is positionally stable.
                groups[groupCount++] = (PGOColumnGroup){first, last, (first + last) / 2,
                                                        bestSupport};
            }
            first = last = bestX = -1;
            bestSupport = -1;
        }
    }
    double bestCost = HUGE_VAL;
    BOOL found = NO;
    for (int i = 0; i < groupCount; i++) for (int j = i + 1; j < groupCount; j++)
        for (int k = j + 1; k < groupCount; k++) {
            double gapA = groups[j].center - groups[i].center;
            double gapB = groups[k].center - groups[j].center;
            if (gapA < frame.width * 0.030 || gapA > frame.width * 0.060 ||
                gapB < frame.width * 0.030 || gapB > frame.width * 0.060) continue;
            double cost = fabs(gapA - frame.width * 0.043) +
                          fabs(gapB - frame.width * 0.043) + 2.0 * fabs(gapA - gapB);
            if (cost < bestCost) {
                bestCost = cost;
                tracks[0] = groups[i].center;
                tracks[1] = groups[j].center;
                tracks[2] = groups[k].center;
                found = YES;
            }
        }
    return found;
}

static int PGOVerticalTicksAtX(PGOFrame frame, int x, PGOTickPair *pair) {
    int from = (int)round(frame.height * 0.27);
    int to = (int)round(frame.height * 0.46);
    int maxGap = MAX(10, (int)round(frame.height * 0.012));
    double gaps[64];
    int gapCount = 0;
    int y = from;
    while (y <= to) {
        if (PGOTrack(PGOPixel(frame, x, y))) { y++; continue; }
        int first = y;
        while (y <= to && !PGOTrack(PGOPixel(frame, x, y))) y++;
        int last = y - 1;
        if (first > from && y <= to && last - first + 1 >= 1 &&
            last - first + 1 <= maxGap && gapCount < 64)
            gaps[gapCount++] = (first + last) / 2.0;
    }
    double best = HUGE_VAL;
    BOOL found = NO;
    for (int i = 0; i < gapCount; i++) for (int j = i + 1; j < gapCount; j++) {
        double distance = gaps[j] - gaps[i];
        if (distance < frame.height * 0.030 || distance > frame.height * 0.055) continue;
        double top = gaps[i] - distance, bottom = gaps[j] + distance - 1;
        if (top < frame.height * 0.27 || top > frame.height * 0.35 ||
            bottom < frame.height * 0.39 || bottom > frame.height * 0.47) continue;
        double cost = fabs(top / frame.height - 0.308) +
                      fabs(bottom / frame.height - 0.429);
        if (cost < best) { best = cost; *pair = (PGOTickPair){gaps[i], gaps[j]}; found = YES; }
    }
    return found;
}

static BOOL PGOVerticalGeometry(PGOFrame frame, int tracks[3], double *top,
                                double *bottom, double *confidence) {
    double first[15], second[15];
    int count = 0;
    for (int track = 0; track < 3; track++)
        for (int x = tracks[track] - 2; x <= tracks[track] + 2; x++) {
            PGOTickPair pair;
            if (PGOVerticalTicksAtX(frame, x, &pair)) {
                first[count] = pair.first;
                second[count] = pair.second;
                count++;
            }
        }
    if (count < 6) return NO;
    double firstSorted[15], secondSorted[15];
    memcpy(firstSorted, first, sizeof(double) * count);
    memcpy(secondSorted, second, sizeof(double) * count);
    double f = PGOMedianDouble(firstSorted, count);
    double s = PGOMedianDouble(secondSorted, count);
    if (s <= f) return NO;
    int inliers = 0;
    for (int i = 0; i < count; i++)
        if (MAX(fabs(first[i] - f), fabs(second[i] - s)) <= 2.5) inliers++;
    if (inliers < (int)ceil(count * 0.80)) return NO;
    *top = f - (s - f);
    *bottom = s + (s - f) - 1;
    double span = *bottom - *top + 1;
    if (span < frame.height * 0.095 || span > frame.height * 0.145) return NO;
    *confidence = (double)inliers / count;
    return YES;
}

static BOOL PGOVerticalCellValue(PGOFrame frame, int track, double top, double bottom,
                                 int *value, double *confidence) {
    double unit = (bottom - top + 1.0) / 15.0;
    if (unit <= 4) return NO;
    int radius = MAX(1, (int)round(unit * 0.12));
    double scores[15];
    for (int cell = 0; cell < 15; cell++) {
        int center = (int)round(top + (cell + 0.5) * unit);
        double slices[5];
        for (int dx = -2; dx <= 2; dx++) {
            int filled = 0;
            for (int y = center - radius; y <= center + radius; y++)
                filled += PGOFill(PGOPixel(frame, track + dx, y));
            slices[dx + 2] = (double)filled / (radius * 2 + 1);
        }
        qsort(slices, 5, sizeof(double), PGOCompareDouble);
        scores[cell] = slices[3];
    }
    int prefix = 0;
    while (prefix < 15 && scores[prefix] >= 0.60) prefix++;
    for (int cell = prefix; cell < 15; cell++) if (scores[cell] >= 0.60) return NO;
    double margin = 1.0;
    for (int cell = 0; cell < 15; cell++) {
        if (cell < prefix && scores[cell] < 0.78) return NO;
        if (cell >= prefix && scores[cell] > 0.22) return NO;
        double signedMargin = cell < prefix ? scores[cell] - 0.5 : 0.5 - scores[cell];
        margin = MIN(margin, signedMargin / 0.28);
    }
    *value = prefix;
    *confidence = MAX(0.0, MIN(1.0, margin));
    return YES;
}

static BOOL PGOVerticalEndpointValue(PGOFrame frame, int track, double top, double bottom,
                                     int *value, double *confidence) {
    double span = bottom - top + 1.0;
    int start = MAX(0, (int)floor(top - 3));
    int end = MIN(frame.height - 1, (int)ceil(bottom + 3));
    int endpoints[7], counts[7], sliceX[7], slices = 0, strongest = 0;
    for (int x = track - 3; x <= track + 3; x++) {
        int found = 0, endpoint = -1;
        for (int y = start; y <= end; y++) if (PGOFill(PGOPixel(frame, x, y))) {
            found++;
            endpoint = y;
        }
        if (found) {
            endpoints[slices] = endpoint;
            counts[slices] = found;
            sliceX[slices] = x;
            slices++;
            strongest = MAX(strongest, found);
        }
    }
    if (!slices) { *value = 0; *confidence = 1.0; return YES; }
    int weights[16] = {0}, total = 0, kept = 0;
    double raw[7], medianValues[7];
    int votes[7], strong = 0;
    for (int i = 0; i < slices; i++)
        if (counts[i] >= MAX(2, (int)ceil(strongest * 0.60)))
            medianValues[strong++] = endpoints[i];
    if (!strong) return NO;
    double medianEndpoint = PGOMedianDouble(medianValues, strong);
    for (int i = 0; i < slices; i++) {
        if (counts[i] < MAX(2, (int)ceil(strongest * 0.60)) ||
            fabs(endpoints[i] - medianEndpoint) > MAX(2.0, span / 15.0 * 0.55)) continue;
        raw[kept] = 15.0 * (endpoints[i] - top + 1.0) / span;
        votes[kept] = MAX(0, MIN(15, (int)round(raw[kept])));
        int distance = abs(sliceX[i] - track);
        int weight = (int[]){6, 4, 2, 1}[MIN(distance, 3)];
        weights[votes[kept]] += weight;
        total += weight;
        kept++;
    }
    if (kept < MIN(3, strong) || !total) return NO;
    int winner = 0;
    for (int n = 1; n <= 15; n++) if (weights[n] > weights[winner]) winner = n;
    if (weights[winner] < (int)ceil(total * 0.75)) return NO;
    double winners[7];
    int winnerCount = 0;
    for (int i = 0; i < kept; i++) if (votes[i] == winner) winners[winnerCount++] = raw[i];
    double residual = fabs(PGOMedianDouble(winners, winnerCount) - winner);
    if (residual > 0.24) return NO;
    *value = winner;
    *confidence = (double)weights[winner] / total *
                  (0.96 + 0.04 * MAX(0.0, 1.0 - residual / 0.5));
    return YES;
}

static BOOL PGODecodeStageVertical(PGOFrame frame, int values[3], int tracksOut[3],
                                   double *confidence) {
    int tracks[3];
    double top, bottom, geometryConfidence;
    if (!PGOSelectVerticalTracks(frame, tracks) ||
        !PGOVerticalGeometry(frame, tracks, &top, &bottom, &geometryConfidence)) return NO;
    int leftToRight[3] = {-1, -1, -1};
    double cellConfidence[3] = {0}, endpointConfidence[3] = {0};
    for (int i = 0; i < 3; i++) {
        int endpoint = -1;
        if (!PGOVerticalCellValue(frame, tracks[i], top, bottom, &leftToRight[i],
                                  &cellConfidence[i]) ||
            !PGOVerticalEndpointValue(frame, tracks[i], top, bottom, &endpoint,
                                      &endpointConfidence[i]) ||
            leftToRight[i] != endpoint) return NO;
    }
    // Fixed portrait capture: stamina, defense, attack from left to right.
    values[0] = leftToRight[2];
    values[1] = leftToRight[1];
    values[2] = leftToRight[0];
    tracksOut[0] = tracks[2];
    tracksOut[1] = tracks[1];
    tracksOut[2] = tracks[0];
    *confidence = geometryConfidence;
    for (int i = 0; i < 3; i++)
        *confidence = MIN(*confidence, MIN(cellConfidence[i], endpointConfidence[i]));
    return YES;
}

@implementation PGOIVDecoder

+ (NSDictionary<NSString *, NSNumber *> *)decodeImageData:(NSData *)data error:(NSError **)error {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    CGImageRef image = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
    if (source) CFRelease(source);
    int width = image ? (int)CGImageGetWidth(image) : 0;
    int height = image ? (int)CGImageGetHeight(image) : 0;
    if (!image || !((width == 1024 && height == 1366) || (width == 512 && height == 683))) {
        if (image) CGImageRelease(image);
        if (error) *error = PGOIVError(1, @"Appraisal frame is not the calibrated upright game window");
        return nil;
    }
    PGOFrame frame = {width, height, calloc((size_t)width * height, 4)};
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(frame.pixels, frame.width, frame.height,
                                                 8, frame.width * 4, space,
                                                 kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context || !frame.pixels) {
        if (context) CGContextRelease(context);
        CGImageRelease(image);
        free(frame.pixels);
        if (error) *error = PGOIVError(2, @"Could not allocate appraisal pixel buffer");
        return nil;
    }
    CGContextDrawImage(context, CGRectMake(0, 0, frame.width, frame.height), image);
    CGContextRelease(context);
    CGImageRelease(image);
    if (getenv("PGO_IV_DEBUG")) {
        PGORGB a = PGOPixel(frame, (int)(frame.width * 0.117), (int)(frame.height * 0.766)),
               b = PGOPixel(frame, (int)(frame.width * 0.117), (int)(frame.height * 0.233));
        fprintf(stderr, "sample top=%d,%d,%d flipped=%d,%d,%d support=%d,%d\n",
                a.r, a.g, a.b, b.r, b.g, b.b,
                PGORowSupport(frame, (int)(frame.height * 0.766)),
                PGORowSupport(frame, (int)(frame.height * 0.901)));
    }

    int rows[3]; double left, right, geometryConfidence;
    BOOL rowsValid = PGOSelectRows(frame, YES, rows);
    BOOL geometryValid = rowsValid && PGOGeometry(frame, rows, &left, &right, &geometryConfidence);
    if (!geometryValid) {
        rowsValid = PGOSelectRows(frame, NO, rows);
        geometryValid = rowsValid && PGOGeometry(frame, rows, &left, &right, &geometryConfidence);
    }
    BOOL valid = geometryValid;
    if (getenv("PGO_IV_DEBUG")) {
        fprintf(stderr, "rows=%d geometry=%d y=%d,%d,%d x=%.2f..%.2f\n",
                rowsValid, geometryValid, rowsValid ? rows[0] : -1,
                rowsValid ? rows[1] : -1, rowsValid ? rows[2] : -1,
                geometryValid ? left : -1, geometryValid ? right : -1);
    }
    int cells[3] = {-1, -1, -1}, endpoints[3] = {-1, -1, -1};
    double cellConfidence[3] = {0}, endpointConfidence[3] = {0};
    for (int i = 0; valid && i < 3; i++) {
        valid = PGOCellValue(frame, rows[i], left, right, &cells[i], &cellConfidence[i]) &&
                PGOEndpointValue(frame, rows[i], left, right, &endpoints[i], &endpointConfidence[i]) &&
                cells[i] == endpoints[i];
        if (getenv("PGO_IV_DEBUG")) fprintf(stderr, "row%d ok=%d cell=%d endpoint=%d\n",
                                            i, valid, cells[i], endpoints[i]);
    }
    if (!valid) {
        int stageValues[3], stageTracks[3];
        double stageConfidence = 0;
        if (PGODecodeStageVertical(frame, stageValues, stageTracks, &stageConfidence)) {
            for (int i = 0; i < 3; i++) {
                cells[i] = endpoints[i] = stageValues[i];
                rows[i] = stageTracks[i];
                cellConfidence[i] = endpointConfidence[i] = stageConfidence;
            }
            geometryConfidence = stageConfidence;
            valid = YES;
        }
    }
    free(frame.pixels);
    if (!valid) {
        if (error) *error = PGOIVError(3, @"Appraisal tracks, divider geometry, cells and endpoints did not independently agree");
        return nil;
    }
    double confidence = geometryConfidence;
    for (int i = 0; i < 3; i++) confidence = MIN(confidence, MIN(cellConfidence[i], endpointConfidence[i]));
    return @{ @"attack": @(cells[0]), @"defense": @(cells[1]), @"stamina": @(cells[2]),
              @"confidence": @(confidence), @"row_attack": @(rows[0]),
              @"row_defense": @(rows[1]), @"row_stamina": @(rows[2]) };
}

@end
