#include <Rinternals.h>
#include <Rversion.h>

SEXP dcRetained_compiled_for(void) {
    return Rf_mkString(R_MAJOR "." R_MINOR);
}
