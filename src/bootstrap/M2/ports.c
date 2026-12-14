/* The bootstrap library uses integer descriptors and writes immediately.
 * There is no executable file to chmod. Reject any such request. */
typedef int FILE;
int fflush(FILE* stream) { return 0; }
int chmod(char* path, int mode) { return -1; }
