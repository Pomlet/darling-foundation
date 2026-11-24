// A client that dies must not block later coordinations of the same file: filecoordinationd has to
// notice the dead client, release its claim and stop waiting for its presenter replies. Office apps that crash or
// get killed otherwise hang every later launch in +[NSFileCoordinator ...] until the daemon restarts.
// Three clients die: one inside its write accessor, one idle after a finished coordination, and one that faults
// after a finished coordination and is killed if its crash handling does not end it.
// usage: nsfilecoordinator-dead-client (spawns itself as the dying clients)
#import <Foundation/Foundation.h>
#include <spawn.h>
#include <signal.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>

extern char** environ;

static void expect(BOOL condition, NSString* what)
{
	if (!condition) {
		NSLog(@"FAIL: %@", what);
		exit(1);
	}
}

static int dieWhileWriting(NSURL* url)
{
	NSFileCoordinator* coordinator = [[NSFileCoordinator alloc] initWithFilePresenter: nil];
	[coordinator coordinateWritingItemAtURL: url options: 0 error: NULL byAccessor: ^(NSURL* writeURL) {
		[@"claimed" writeToURL: writeURL atomically: NO encoding: NSUTF8StringEncoding error: NULL];
		kill(getpid(), SIGKILL);
	}];
	return 1;
}

static int dieIdle(NSURL* url)
{
	NSFileCoordinator* coordinator = [[NSFileCoordinator alloc] initWithFilePresenter: nil];
	[coordinator coordinateWritingItemAtURL: url options: 0 error: NULL byAccessor: ^(NSURL* writeURL) {
		[@"finished" writeToURL: writeURL atomically: NO encoding: NSUTF8StringEncoding error: NULL];
	}];
	printf("ready\n");
	fflush(stdout);
	// Block in a Mach semaphore wait, as the threads of a killed Office app are.
	dispatch_semaphore_wait(dispatch_semaphore_create(0), DISPATCH_TIME_FOREVER);
	return 1;
}

static int faultAfterCoordinating(NSURL* url)
{
	NSFileCoordinator* coordinator = [[NSFileCoordinator alloc] initWithFilePresenter: nil];
	[coordinator coordinateWritingItemAtURL: url options: 0 error: NULL byAccessor: ^(NSURL* writeURL) {
		[@"faulting" writeToURL: writeURL atomically: NO encoding: NSUTF8StringEncoding error: NULL];
	}];
	printf("ready\n");
	fflush(stdout);
	*(volatile int*)8 = 0;
	return 1;
}

static pid_t spawnClient(const char* argv0, const char* mode, NSString* path, int* readyPipe)
{
	posix_spawn_file_actions_t actions;
	posix_spawn_file_actions_init(&actions);
	int fds[2];
	if (readyPipe) {
		expect(pipe(fds) == 0, @"creating the ready pipe");
		posix_spawn_file_actions_adddup2(&actions, fds[1], STDOUT_FILENO);
		posix_spawn_file_actions_addclose(&actions, fds[0]);
	}
	pid_t child;
	char* childArgs[] = { (char*)argv0, (char*)mode, (char*)[path fileSystemRepresentation], NULL };
	expect(posix_spawn(&child, argv0, &actions, NULL, childArgs, environ) == 0, @"spawning the client");
	posix_spawn_file_actions_destroy(&actions);
	if (readyPipe) {
		close(fds[1]);
		*readyPipe = fds[0];
	}
	return child;
}

static void expectCoordinationFinishes(NSURL* url, NSString* what)
{
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
		NSFileCoordinator* coordinator = [[NSFileCoordinator alloc] initWithFilePresenter: nil];
		[coordinator coordinateWritingItemAtURL: url options: 0 error: NULL byAccessor: ^(NSURL* writeURL) {
			[@"next" writeToURL: writeURL atomically: NO encoding: NSUTF8StringEncoding error: NULL];
		}];
		[coordinator release];
		dispatch_semaphore_signal(done);
	});
	expect(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC)) == 0, what);
}

int main(int argc, char** argv)
{
	@autoreleasepool {
		if (argc == 3 && strcmp(argv[1], "writing") == 0)
			return dieWhileWriting([NSURL fileURLWithPath: [NSString stringWithUTF8String: argv[2]]]);
		if (argc == 3 && strcmp(argv[1], "idle") == 0)
			return dieIdle([NSURL fileURLWithPath: [NSString stringWithUTF8String: argv[2]]]);
		if (argc == 3 && strcmp(argv[1], "fault") == 0)
			return faultAfterCoordinating([NSURL fileURLWithPath: [NSString stringWithUTF8String: argv[2]]]);

		NSString* path = [NSTemporaryDirectory() stringByAppendingPathComponent: [[NSProcessInfo processInfo] globallyUniqueString]];
		NSURL* url = [NSURL fileURLWithPath: path];

		int status = 0;
		pid_t child = spawnClient(argv[0], "writing", path, NULL);
		waitpid(child, &status, 0);
		expect(WIFSIGNALED(status) && WTERMSIG(status) == SIGKILL, @"the client died inside its write accessor");
		expect([[NSString stringWithContentsOfFile: path encoding: NSUTF8StringEncoding error: NULL] isEqualToString: @"claimed"],
		       @"the client got its write claim before dying");
		expectCoordinationFinishes(url, @"a coordinated write after the client that died writing finished within 20 s");

		int ready;
		child = spawnClient(argv[0], "idle", path, &ready);
		char line[8] = { 0 };
		expect(read(ready, line, sizeof(line) - 1) > 0 && strncmp(line, "ready", 5) == 0, @"the idle client finished its coordination");
		close(ready);
		kill(child, SIGKILL);
		waitpid(child, &status, 0);
		expect(WIFSIGNALED(status), @"the idle client was killed");
		expectCoordinationFinishes(url, @"a coordinated write after the client that died idle finished within 20 s");

		child = spawnClient(argv[0], "fault", path, &ready);
		memset(line, 0, sizeof(line));
		expect(read(ready, line, sizeof(line) - 1) > 0 && strncmp(line, "ready", 5) == 0, @"the faulting client finished its coordination");
		close(ready);
		for (int i = 0; i < 50 && waitpid(child, &status, WNOHANG) == 0; i++)
			usleep(100000);
		if (waitpid(child, &status, WNOHANG) == 0) {
			kill(child, SIGKILL);
			waitpid(child, &status, 0);
		}
		expect(WIFSIGNALED(status), @"the faulting client died");
		expectCoordinationFinishes(url, @"a coordinated write after the client that faulted finished within 20 s");

		[[NSFileManager defaultManager] removeItemAtPath: path error: NULL];
		NSLog(@"PASS: a dead client's file coordination claim is released");
	}
	return 0;
}
