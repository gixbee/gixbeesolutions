import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/repositories/hiring_repository.dart';

void main() {
  final requests = <RequestOptions>[];

  HiringRepository repository(Object Function(RequestOptions) reply) {
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      requests.add(request);
      handler.resolve(Response(
        requestOptions: request,
        statusCode: 200,
        data: reply(request),
      ));
    }));
    return HiringRepository(dio);
  }

  setUp(requests.clear);

  test('a profile page preserves match metadata and feed-wide counts',
      () async {
    final repo = repository((_) => {
          'profiles': [
            {'id': 'a', 'name': 'Electrician', 'count': 21, 'active': true},
            {'id': 'b', 'name': 'Painter', 'count': 3, 'active': true},
            {'id': 'c', 'name': 'Plumber', 'count': 0, 'active': false},
          ],
          'items': [
            {
              'id': 'job',
              'match': {
                'matchedProfileId': 'a',
                'matchedProfileName': 'Electrician',
                'matchedPosition': 'Electrician',
              },
              'expiresAt': '2026-12-17T07:30:00Z',
              'businessLogoUrl': '/img/company.webp',
              'businessCategory': 'Services',
            },
          ],
          'total': 21,
          'allTotal': 24,
        });
    final result = await repo.getMatchedJobsPage(page: 2, profileId: 'a');
    expect(requests.single.queryParameters, {
      'page': 2,
      'limit': 20,
      'profilesOnly': true,
      'includeOffers': true,
      'profileId': 'a',
    });
    expect(result.page, 2);
    expect(result.total, 21);
    expect(result.allTotal, 24);
    expect(result.profiles.last.active, isFalse);
    final job = result.items.single;
    expect(job.matchedProfileId, 'a');
    expect(job.matchedPosition, 'Electrician');
    expect(job.businessLogoUrl, '/img/company.webp');
    expect(job.businessCategory, 'Services');
    expect(job.expiresAt, DateTime.utc(2026, 12, 17, 7, 30));
  });

  test('an attached resume requires explicit contact consent', () async {
    final repo = repository((_) => {'status': 'APPLIED'});
    const resume = '/resume.pdf';
    await repo.expressInterest('1', profileId: 'a', resumeUrl: resume);
    expect(requests.single.data, {'profileId': 'a', 'shareContact': false});
    await repo.expressInterest('1',
        profileId: 'a', resumeUrl: resume, shareContact: true);
    expect(requests.last.data,
        {'profileId': 'a', 'shareContact': true, 'resumeUrl': resume});
  });

  test('all pages of applications are read without duplicate cards', () async {
    final repo = repository((request) {
      final page = request.queryParameters['page'] as int;
      final limit = request.queryParameters['limit'] as int;
      return [
        for (var i = 0; i < (page == 1 ? limit : 2); i++)
          {'id': (page == 1 ? i : limit - 1 + i).toString()},
      ];
    });
    final apps = await repo.getMyApplications();
    expect(requests.map((r) => r.queryParameters['page']), [1, 2]);
    expect(apps.length, requests.first.queryParameters['limit'] + 1);
    expect(apps.map((a) => a.id).toSet(), hasLength(apps.length));
  });
}
