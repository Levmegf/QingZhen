import Foundation

// A single-use worker. EOF releases the gate after jobs.json is ready.
// An unused worker exits on timeout, parent exit, or queue removal.
final class Worker {
    let process=Process(),output=Pipe(),input=Pipe()
    let directory:URL
    init(_ dir:URL)throws{
        directory=dir
        process.executableURL=resources.appendingPathComponent("runtime/bin/python3.12")
        process.arguments=["-I","-B",resources.appendingPathComponent("core/jobs.py").path,dir.path,"--standby"]
        process.currentDirectoryURL=session
        process.environment=["PATH":"/usr/bin:/bin","LANG":"en_US.UTF-8","VECLIB_MAXIMUM_THREADS":"1","OPENBLAS_NUM_THREADS":"1"]
        process.standardInput=input
        process.standardOutput=output
        try process.run()
    }
    func releaseGate(){try? input.fileHandleForWriting.close()}
}
