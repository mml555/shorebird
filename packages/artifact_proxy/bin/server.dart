import 'dart:io';

import 'package:artifact_proxy/artifact_proxy.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_hotreload/shelf_hotreload.dart';

Future<void> main() async {
  final isDev = Platform.environment['DEV'] == 'true';
  final client = ArtifactManifestClient(
    manifestBaseUrl: Platform.environment['MANIFEST_BASE_URL'],
  );
  final handler = Platform.environment['STORAGE_BASE_URL'] != null
      ? artifactProxyHandler(
          client: client,
          storageBaseUrl: Platform.environment['STORAGE_BASE_URL']!,
        )
      : artifactProxyHandler(client: client);
  final ip = bindAddressFromEnvironment(Platform.environment);
  final port = int.parse(Platform.environment['PORT'] ?? '8080');

  // Hot-reload is enabled when the DEBUG environment variable is set to true.
  if (isDev) return withHotreload(() => serve(handler, ip, port));

  await serve(handler, ip, port);
}

Future<HttpServer> serve(Handler proxy, InternetAddress ip, int port) async {
  const pipeline = Pipeline();
  final handler = pipeline.addMiddleware(logRequests()).addHandler(proxy);
  final server = await shelf_io.serve(handler, ip, port);
  server.autoCompress = true;
  return server;
}
