def fir_reference(x, coeffs):

    coeffs_L = len(coeffs)
    y = []

    for i in range(len(x)):
        acc = 0
        for j in range(coeffs_L):
            if i - j >= 0:                  # check if it exists
                acc += x[i - j] * coeffs[j]
                # if not, that sample is before the stream and will contribute 0
        y.append(acc)                          # one finished output per i

    return y                                    # after all outputs computed


# Testing reference function
coeffs = [1, 2, 3, 4]
x =      [1, 0, 0, 0, 0, 0]
print(fir_reference(x, coeffs))