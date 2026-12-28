import 'dart:async';

import 'package:mymediascanner/domain/repositories/i_tmdb_account_sync_repository.dart';
import 'package:mymediascanner/domain/usecases/record_film_collection_usecase.dart';

class ConvertBridgeToLocalItemUseCase {
  ConvertBridgeToLocalItemUseCase(this.repo, this.recordFilmCollection);
  final ITmdbAccountSyncRepository repo;
  final RecordFilmCollectionUseCase recordFilmCollection;

  Future<String> call(String bridgeId) async {
    final mediaItemId = await repo.convertBridgeToLocalItem(bridgeId);
    unawaited(recordFilmCollection(mediaItemId));
    return mediaItemId;
  }
}
