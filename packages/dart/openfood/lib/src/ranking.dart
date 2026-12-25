part of '../openfood.dart';

/// Scores a page of candidates when [RankingStrategy.custom] is selected.
/// Return one signed 64-bit score per candidate in request order. Higher scores
/// rank first. A callback failure fails the operation. Calls for independent
/// operations may overlap.
typedef FoodRanker =
    FutureOr<Iterable<BigInt>> Function(RankingRequest request);

/// A food record to score, with the priority of its provider.
final class RankingCandidate {
  const RankingCandidate({required this.food, required this.priority});

  final Food food;
  final int priority;
}

/// The candidates passed to a [FoodRanker].
final class RankingRequest {
  RankingRequest._(
    this.query,
    Iterable<RankingCandidate> candidates,
    this.cancellation,
  ) : candidates = List.unmodifiable(candidates);

  /// The search text, or an empty string for a barcode lookup.
  final String query;

  /// Projected source records before the SDK groups matching records.
  final List<RankingCandidate> candidates;
  final CancellationSignal cancellation;
}

Future<wire.BridgeRankerResponse> _invokeRanker(
  FoodRanker ranker,
  wire.BridgeRankerRequest request,
  wire.BridgeCancellation cancellation,
) {
  final signal = _AttemptCancellation(cancellation);
  const cancelled = wire.BridgeRankerResponse(
    error: wire.BridgeError(code: wire.BridgeErrorCode.cancelled),
  );
  return _runHostCallback(signal, cancelled, () async {
    try {
      final candidates = (jsonDecode(request.candidatesJson) as List<Object?>)
          .map((value) {
            final candidate = value as Map<String, Object?>;
            return RankingCandidate(
              food: Food.fromJson(candidate['food'] as Map<String, Object?>),
              priority: candidate['priority'] as int,
            );
          })
          .toList(growable: false);
      final scores = await ranker(
        RankingRequest._(request.query, candidates, signal),
      );
      return wire.BridgeRankerResponse(
        scores: scores
            .take(candidates.length + 1)
            .map((score) => score.toString())
            .toList(growable: false),
      );
    } catch (error) {
      return wire.BridgeRankerResponse(error: _hostFailure(error));
    }
  });
}
